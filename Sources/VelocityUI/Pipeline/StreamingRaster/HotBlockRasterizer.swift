// HotBlockRasterizer.swift

#if canImport(UIKit)
import UIKit
import SwaTex
import SwaTexRender

/// Rasterizes one still-growing hot text block into fixed-height pixel-row tiles. A pure append
/// re-renders only the tiles under the tail's dirty band, drawing just the line fragments that
/// reach them; tiles above keep their `CGImage` identity so the cell never re-uploads them.
/// Anything else resets through one canonical `rasterizeText`. One instance per hot block,
/// owned by `HotBlockRasterizerStore`.
final class HotBlockRasterizer {
    static let defaultMaxTileByteCost = 1 << 20

    let measurer = HotBlockMeasurer()
    /// Byte ceiling for one tile's bitmap (`rasterByteCost`); fixes the tile's row count.
    let maxTileByteCost: Int

    /// Current tiles, top to bottom. Tile `k` covers block points
    /// `[k * tilePointHeight, min((k + 1) * tilePointHeight, height))`.
    private(set) var tiles: [CGImage] = []
    /// Whole points, so every tile boundary lands on an integer pixel row at an integral scale.
    private(set) var tilePointHeight: CGFloat = 0
    private(set) var canvasPixelWidth = 0
    private(set) var scale: CGFloat = 0
    private var lastSize: CGSize = .zero
    /// One image equal to every tile stacked -- the reset render, or `finish()`'s composite.
    /// `nil` once an append replaces a tile.
    private var composedImage: CGImage?
    private var leadingBar: LeadingBar?
    private var contentUTF8Count = 0
    private(set) var lastRedrawnPixelArea = 0

    /// Tail geometry recorded after every append, consumed by the next one (see `+Tiles`).
    var tail = TailMetrics()

    /// Stored test-only observability state -- see HotBlockRasterizer+TestHooks.swift.
    let _testHooks = HotBlockRasterizerTestHooks()

    init(maxTileByteCost: Int = HotBlockRasterizer.defaultMaxTileByteCost) {
        self.maxTileByteCost = max(1, maxTileByteCost)
    }

    /// Appends `descriptor`'s current content (its full text so far -- `HotBlockMeasurer`
    /// computes the delta internally) at `width`. `content` is `nil` only on a degenerate size:
    /// paint nothing yet, retry on a later call.
    ///
    /// `formulaCache`/`fontProvider` should be `RenderEnvironment.formulaCache`/`.mathFontProvider`
    /// -- same instances the sealed path uses -- so a hot inline formula matches its sealed render.
    func append(
        _ descriptor: TextDescriptor, width: CGFloat, scale: CGFloat,
        formulaCache: FormulaCache? = nil, fontProvider: KaTeXFontProvider? = nil
    ) -> (height: CGFloat, content: CodeBodyLayerContent?) {
        let (height, appended) = measurer.measure(descriptor, width: width, formulaCache: formulaCache, fontProvider: fontProvider)
        let size = CGSize(width: width, height: height)
        lastSize = size
        lastRedrawnPixelArea = 0
        _testHooks.beginAppend()
        defer { contentUTF8Count = descriptor.content.utf8.count }

        guard size.width > 0, size.height > 0 else {
            tiles = []
            composedImage = nil
            return (height, nil)
        }

        let bar = LeadingBar(descriptor)
        if appended, canAppendTiles(descriptor, scale: scale, bar: bar) {
            let delta = String(descriptor.content.utf8.dropFirst(contentUTF8Count)) ?? ""
            if let result = appendTiles(delta: delta, height: height, bar: bar) {
                tiles = result.tiles
                composedImage = nil
                lastRedrawnPixelArea = result.redrawnRows * canvasPixelWidth
                _testHooks.lastAppendWasIncremental = true
                recordTailMetrics(appendedDelta: delta)
                return (height, content)
            }
        }
        reset(descriptor, size: size, scale: scale, bar: bar, formulaCache: formulaCache, fontProvider: fontProvider)
        return (height, content)
    }

    private func canAppendTiles(_ descriptor: TextDescriptor, scale: CGFloat, bar: LeadingBar?) -> Bool {
        !tiles.isEmpty && scale == self.scale && Self.isIntegral(scale)
            && descriptor.ruleColor == nil && bar == leadingBar
    }

    /// Non-append path (first call, width/attribute change, math/divergent-style runs, rule,
    /// scale change): one `rasterizeText` render, so every edge case it handles stays in one
    /// place. Tiles are `cropping(to:)` views of that image -- no pixel copy.
    private func reset(
        _ descriptor: TextDescriptor, size: CGSize, scale: CGFloat, bar: LeadingBar?,
        formulaCache: FormulaCache?, fontProvider: KaTeXFontProvider?
    ) {
        tiles = []
        composedImage = nil
        self.scale = scale
        leadingBar = bar
        guard let image = rasterizeText(descriptor, size: size, scale: scale, formulaCache: formulaCache, fontProvider: fontProvider) else { return }
        composedImage = image
        canvasPixelWidth = image.width
        lastRedrawnPixelArea = image.width * image.height

        let rowCost = max(1, rasterByteCost(bytesPerRow: image.bytesPerRow, height: 1))
        let maxRows = max(1, maxTileByteCost / rowCost)
        // A non-integral scale can't put tile seams on whole pixel rows: one tile, always reset.
        tilePointHeight = Self.isIntegral(scale) ? max(1, (CGFloat(maxRows) / scale).rounded(.down)) : size.height
        var cropped: [CGImage] = []
        for k in 0..<tileCount(forHeight: size.height) {
            let rows = pixelRows(ofTile: k, imageHeight: image.height)
            guard !rows.isEmpty,
                  let tile = image.cropping(to: CGRect(x: 0, y: rows.lowerBound, width: image.width, height: rows.length))
            else { break }
            cropped.append(tile)
        }
        tiles = cropped
        recordTailMetrics(resetContent: descriptor.content)
    }

    /// The tiles as stacked-chunk layer content -- the transport `RenderCell.reconcileChunkLayers`
    /// already uses for code bodies, which skips layers whose image identity is unchanged.
    var content: CodeBodyLayerContent? {
        guard !tiles.isEmpty else { return nil }
        let width = CGFloat(canvasPixelWidth) / scale
        let chunks = tiles.indices.map { k in
            CodeBodyChunk(image: tiles[k], size: CGSize(width: width, height: bandHeight(ofTile: k, height: lastSize.height)))
        }
        return CodeBodyLayerContent(
            chunks: chunks, tailImage: nil, tailSize: .zero,
            sealedSize: CGSize(width: width, height: lastSize.height)
        )
    }

    /// One bitmap for the block's frozen cache entry, without re-measuring. `nil` before any
    /// successful `append`. Several tiles compose once here -- O(height) per block at seal, not
    /// per token.
    func finish() -> (size: CGSize, image: CGImage)? {
        guard !tiles.isEmpty else { return nil }
        if let composedImage { return (lastSize, composedImage) }
        if tiles.count == 1 { return (lastSize, tiles[0]) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: CGFloat(canvasPixelWidth) / scale, height: lastSize.height), format: format
        )
        let composed = renderer.image { _ in
            for (k, tile) in tiles.enumerated() {
                UIImage(cgImage: tile, scale: scale, orientation: .up)
                    .draw(at: CGPoint(x: 0, y: CGFloat(k) * tilePointHeight))
            }
        }.cgImage.flatMap(trimmedToCanvas)
        guard let composed else { return nil }
        composedImage = composed
        return (lastSize, composed)
    }

    // MARK: - Tile geometry

    func tileCount(forHeight height: CGFloat) -> Int {
        guard tilePointHeight > 0, height > 0 else { return 0 }
        return Int((height / tilePointHeight).rounded(.up))
    }

    func bandHeight(ofTile k: Int, height: CGFloat) -> CGFloat {
        min(tilePointHeight, height - CGFloat(k) * tilePointHeight)
    }

    /// Pixel rows tile `k` covers in a full-block image `imageHeight` rows tall.
    private func pixelRows(ofTile k: Int, imageHeight: Int) -> TileRange {
        let top = min(imageHeight, Int((CGFloat(k) * tilePointHeight * scale).rounded()))
        let bottom = min(imageHeight, Int((CGFloat(k + 1) * tilePointHeight * scale).rounded()))
        return TileRange(lowerBound: top, upperBound: max(top, bottom))
    }

    /// A renderer can round a width of `canvasPixelWidth / scale` points up by one pixel; crop it
    /// back so every tile and composite has exactly the reset image's width.
    func trimmedToCanvas(_ image: CGImage) -> CGImage? {
        if image.width == canvasPixelWidth { return image }
        guard image.width > canvasPixelWidth else { return nil }
        return image.cropping(to: CGRect(x: 0, y: 0, width: canvasPixelWidth, height: image.height))
    }

    static func isIntegral(_ scale: CGFloat) -> Bool {
        scale >= 1 && scale == scale.rounded()
    }
}

/// The blockquote bar `rasterizeText` fills before the text -- a change to it repaints every row.
struct LeadingBar: Equatable {
    let color: VColorDescriptor
    let width: CGFloat

    init?(_ descriptor: TextDescriptor) {
        guard let color = descriptor.leadingBarColor, descriptor.leadingBarWidth > 0 else { return nil }
        self.color = color
        self.width = descriptor.leadingBarWidth
    }
}
#endif
