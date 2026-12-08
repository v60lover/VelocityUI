// MediaDispatcher+Tiles.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

/// Read side of tiled paragraph rasters: which tiles a viewport needs, and the stacked-chunk
/// content built from whatever tiles are stored (a missing tile is a blank chunk, never a
/// stretched neighbour).
extension MediaDispatcher {
    /// The tile grid of a paragraph tall enough to be kept as tiles, else `nil`.
    static func tileGrid(for fragment: Fragment, scale: CGFloat) -> TextTileGrid? {
        guard case .text(let descriptor) = fragment.content, descriptor.ruleColor == nil else { return nil }
        return TextTileGrid(blockHeight: fragment.frame.height, scale: scale)
    }

    /// Tiles of `fragment` that touch `window` (cell coordinates).
    static func demandedTiles(of grid: TextTileGrid, fragment: Fragment, window: CGRect) -> Range<Int> {
        let top = max(window.minY, fragment.frame.minY) - fragment.frame.minY
        let bottom = min(window.maxY, fragment.frame.maxY) - fragment.frame.minY
        guard bottom > top else { return 0..<0 }
        return grid.tiles(intersecting: top, bottom)
    }

    /// Tile `k` from the resident tier, else promoted from `BitmapCache`. `nil` when absent, its
    /// pixel height does not match the grid.
    func tileBitmap(_ key: BlockKey, _ k: Int, grid: TextTileGrid) -> CGImage? {
        let expectedRows = Int((grid.bandHeight(ofTile: k) * grid.scale).rounded())
        let tileKey = key.tile(k)
        if let resident = visibleBlockStore.artifact(for: tileKey),
           abs(resident.image.height - expectedRows) <= 1 {
            return resident.image
        }
        guard let artifact = bitmapCache.artifact(for: tileKey), abs(artifact.image.height - expectedRows) <= 1
        else { return nil }
        visibleBlockStore.promote(artifact, for: tileKey, from: bitmapCache)
        return artifact.image
    }

    /// Demanded tiles of `fragment` that are in neither tier.
    func missingTiles(
        for fragment: Fragment, key: BlockKey, grid: TextTileGrid, window: CGRect
    ) -> [Int] {
        Self.demandedTiles(of: grid, fragment: fragment, window: window).filter {
            tileBitmap(key, $0, grid: grid) == nil
        }
    }

    /// Chunks for the demanded tiles, with one blank spacer above and below so the stack keeps
    /// the block's full height. Without a `window`, only tiles already resident are shown.
    /// Resident tiles outside the window are demoted, so a long paragraph keeps a bounded set.
    func tiledContent(
        key: BlockKey, grid: TextTileGrid, canvasWidth: CGFloat, window: (fragment: Fragment, rect: CGRect)?
    ) -> TiledLayerContent {
        let demand: Range<Int>
        if let window {
            demand = Self.demandedTiles(of: grid, fragment: window.fragment, window: window.rect)
            visibleBlockStore.demoteTiles(of: key, outside: demand, to: bitmapCache)
        } else {
            let resident = visibleBlockStore.residentTileIndices(of: key).filter { $0 < grid.count }
            demand = (resident.first ?? 0)..<((resident.last ?? -1) + 1)
        }
        var chunks: [TileChunk] = []
        if let first = demand.first, first > 0 {
            chunks.append(TileChunk(image: nil, size: CGSize(width: canvasWidth, height: CGFloat(first) * grid.pointHeight)))
        }
        for k in demand {
            let image = tileBitmap(key, k, grid: grid)
            let width = image.map { CGFloat($0.width) / grid.scale } ?? canvasWidth
            chunks.append(TileChunk(image: image, size: CGSize(width: width, height: grid.bandHeight(ofTile: k))))
        }
        if let last = demand.last, last + 1 < grid.count {
            let top = CGFloat(last + 1) * grid.pointHeight
            chunks.append(TileChunk(image: nil, size: CGSize(width: canvasWidth, height: grid.blockHeight - top)))
        }
        return TiledLayerContent(chunks: chunks, size: CGSize(width: canvasWidth, height: grid.blockHeight))
    }
}
#endif
