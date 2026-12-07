// TextRasteriser+Tiles.swift

#if canImport(UIKit)
import UIKit
import SwaTex
import SwaTexRender

/// TextKit 2 stack for one descriptor. `manager` does not retain `storage`, so keep both alive.
struct TextKitLayout {
    let storage: NSTextContentStorage
    let manager: NSTextLayoutManager
}

/// Builds the layout `rasterizeText` and `rasterizeTextTiles` both draw from, so they wrap alike.
nonisolated func makeTextKitLayout(
    _ descriptor: TextDescriptor, layoutWidth: CGFloat, scale: CGFloat,
    formulaCache: FormulaCache?, fontProvider: KaTeXFontProvider?
) -> TextKitLayout {
    let storage = NSTextContentStorage()
    let container = NSTextContainer(size: CGSize(width: layoutWidth, height: .greatestFiniteMagnitude))
    // Zero TextKit's legacy 5pt-per-side inset so wrap width and glyph origin match measurement.
    container.lineFragmentPadding = 0
    container.lineBreakMode = NSLineBreakMode(rawValue: descriptor.lineBreakMode) ?? .byWordWrapping
    container.maximumNumberOfLines = descriptor.lineLimit ?? 0
    let lm = NSTextLayoutManager()
    lm.textContainer = container
    storage.addTextLayoutManager(lm)
    storage.performEditingTransaction {
        storage.attributedString = descriptor.attributedString(
            formulaCache: formulaCache, fontProvider: fontProvider, scale: scale
        )
    }
    return TextKitLayout(storage: storage, manager: lm)
}

/// Widest laid-out line plus `inkGuard`, rounded up to a whole device pixel.
nonisolated func textCanvasWidth(
    _ lm: NSTextLayoutManager, outputWidth: CGFloat, inkGuard: CGFloat, scale: CGFloat
) -> CGFloat {
    var widestLine: CGFloat = 0
    lm.enumerateTextLayoutFragments(from: lm.documentRange.location, options: [.ensuresLayout]) { fragment in
        widestLine = max(widestLine, fragment.layoutFragmentFrame.maxX)
        return true
    }
    let canvasWidth = max(outputWidth, widestLine + inkGuard)
    return scale > 0 ? (canvasWidth * scale).rounded(.up) / scale : canvasWidth
}

/// Tiles drawn by `rasterizeTextTiles`, with the block canvas they belong to.
struct TextTileRaster: @unchecked Sendable {
    /// Whole-block canvas in points: full width, measured height.
    let canvasSize: CGSize
    let tiles: [(index: Int, image: CGImage)]
}

/// Draws only tiles `tileIndices` of a tall text block, each pixel-equal to the same rows of a
/// whole `rasterizeText` render. Lays the block out once and draws just the lines near each
/// band, so cost follows the demanded tiles, not the block height. `nil` for a thematic break
/// (a rule is not line-based) or a degenerate size; the caller draws whole.
nonisolated func rasterizeTextTiles(
    _ descriptor: TextDescriptor,
    layoutWidth: CGFloat,
    outputSize: CGSize,
    scale: CGFloat,
    grid: TextTileGrid,
    tileIndices: [Int],
    inkGuard: CGFloat = 2,
    formulaCache: FormulaCache? = nil,
    fontProvider: KaTeXFontProvider? = nil
) -> TextTileRaster? {
    guard outputSize.width > 0, outputSize.height > 0, layoutWidth > 0, descriptor.ruleColor == nil else { return nil }
    let layout = makeTextKitLayout(
        descriptor, layoutWidth: layoutWidth, scale: scale, formulaCache: formulaCache, fontProvider: fontProvider
    )
    let lm = layout.manager
    let canvasWidth = textCanvasWidth(lm, outputWidth: outputSize.width, inkGuard: inkGuard, scale: scale)
    let canvasPixelWidth = Int((canvasWidth * scale).rounded())
    let bar = LeadingBar(descriptor)
    let slack = tileInkSlack
    var tiles: [(index: Int, image: CGImage)] = []
    for k in tileIndices.sorted() where k >= 0 && k < grid.count {
        let top = CGFloat(k) * grid.pointHeight
        guard let found = TextTileRenderer.collectLines(
                  in: lm, reaching: top - slack, until: top + grid.bandHeight(ofTile: k) + slack,
                  scale: scale, canvasPixelWidth: canvasPixelWidth
              ),
              let tile = TextTileRenderer.renderTile(
                  k, grid: grid, lines: found.lines, slack: slack, bar: bar, canvasPixelWidth: canvasPixelWidth
              )
        else { return nil }
        tiles.append((k, tile.image))
    }
    return TextTileRaster(canvasSize: CGSize(width: canvasWidth, height: outputSize.height), tiles: tiles)
}

/// Extra reach, in points, around a tile when picking lines to draw, so ink that overflows a
/// line box still lands. An extra line is harmless: it inks only pixels a fresh render inks too.
private let tileInkSlack: CGFloat = 48
#endif
