// HotBlockRasterizerStore+Seal.swift

#if canImport(UIKit)
import UIKit
import SwaTex
import SwaTexRender

/// A hot paragraph's pixels at seal: one composed bitmap for a short block, or the hot tiles
/// as-is for a tall one so no full-height image is ever built.
enum SealedHotText {
    case bitmap(size: CGSize, image: CGImage)
    case tiles(SealedTiles)
}

struct SealedTiles {
    let grid: TextTileGrid
    let images: [CGImage]
    /// Canvas width in points, shared by every tile.
    let canvasWidth: CGFloat

    var size: CGSize { CGSize(width: canvasWidth, height: grid.blockHeight) }

    /// Tiles as stacked-chunk content, the transport hot tiles already use.
    var content: CodeBodyLayerContent {
        CodeBodyLayerContent(
            chunks: images.indices.map {
                CodeBodyChunk(image: images[$0], size: CGSize(width: canvasWidth, height: grid.bandHeight(ofTile: $0)))
            },
            tailImage: nil, tailSize: .zero, sealedSize: size
        )
    }
}

extension HotBlockRasterizerStore {
    /// Like `finalize`, but a tall block hands over its tiles instead of composing them.
    func seal(_ key: BlockKey, expectedContentHash: Int) -> SealedHotText? {
        guard let entry = takeEntry(key), entry.contentHash == expectedContentHash else { return nil }
        if let tiled = entry.rasterizer.sealedTiles() {
            return .tiles(SealedTiles(grid: tiled.grid, images: tiled.tiles, canvasWidth: tiled.canvasWidth))
        }
        return entry.rasterizer.finish().map { .bitmap(size: $0.size, image: $0.image) }
    }

    /// Catches the live hot rasterizer up to `descriptor`, then seals it. `nil` without appending
    /// when `key` has no live entry.
    func catchUpAndSeal(
        _ key: BlockKey, descriptor: TextDescriptor, width: CGFloat, scale: CGFloat, contentHash: Int,
        formulaCache: FormulaCache? = nil, fontProvider: KaTeXFontProvider? = nil
    ) -> SealedHotText? {
        guard entries[key] != nil else { return nil }
        _ = append(
            descriptor, width: width, scale: scale, contentHash: contentHash, for: key,
            formulaCache: formulaCache, fontProvider: fontProvider
        )
        return seal(key, expectedContentHash: contentHash)
    }
}
#endif
