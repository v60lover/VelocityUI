// MediaDispatcher+Tiles.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

/// Read side of tiled paragraph and code-body rasters: which tiles a viewport needs, and the stacked-chunk
/// content built from whatever tiles are stored (a missing tile is a blank chunk, never a
/// stretched neighbour).
extension MediaDispatcher {
    /// The tile grid of a paragraph or code body tall enough to be kept as tiles, else `nil`.
    static func tileGrid(for fragment: Fragment, scale: CGFloat) -> TextTileGrid? {
        guard case .text(let descriptor) = fragment.content, descriptor.ruleColor == nil else { return nil }
        if case .header = descriptor.codeBlockRole { return nil }
        return TextTileGrid(blockHeight: fragment.frame.height, scale: scale)
    }

    static func isCodeBody(_ fragment: Fragment) -> Bool {
        guard case .text(let descriptor) = fragment.content, case .body = descriptor.codeBlockRole else { return false }
        return true
    }

    /// Tiles of `fragment` that touch `window` (cell coordinates).
    static func demandedTiles(of grid: TextTileGrid, fragment: Fragment, window: CGRect) -> Range<Int> {
        let top = max(window.minY, fragment.frame.minY) - fragment.frame.minY
        let bottom = min(window.maxY, fragment.frame.maxY) - fragment.frame.minY
        guard bottom > top else { return 0..<0 }
        return grid.tiles(intersecting: top, bottom)
    }

    /// Tile `k` from the resident tier, else promoted from the frozen tier. `nil` when absent, its
    /// pixel height does not match the grid, or (code bodies) it was drawn for another `identity`.
    func tileBitmap(_ key: BlockKey, _ k: Int, grid: TextTileGrid, identity: CodeBodyRasterIdentity? = nil) -> CGImage? {
        let expectedRows = Int((grid.bandHeight(ofTile: k) * grid.scale).rounded())
        let tileKey = key.tile(k)
        if let resident = visibleBlockStore.artifact(for: tileKey),
           abs(resident.image.height - expectedRows) <= 1, identity == nil || resident.codeBodyIdentity == identity {
            return resident.image
        }
        guard let artifact = frozenBitmapStore.artifact(for: tileKey), abs(artifact.image.height - expectedRows) <= 1,
              identity == nil || artifact.codeBodyIdentity == identity
        else { return nil }
        visibleBlockStore.promote(artifact, for: tileKey, from: frozenBitmapStore)
        return artifact.image
    }

    /// Point width of any stored tile of `key` (all tiles of a block share one canvas width), so a
    /// code body keeps its scroll width while its own window is still blank.
    func knownTileWidth(of key: BlockKey, scale: CGFloat) -> CGFloat? {
        let size = visibleBlockStore.anyTileSize(of: key) ?? frozenBitmapStore.anyTileSize(of: key)
        return size.map { $0.width }
    }

    /// Demanded tiles of `fragment` that are in neither tier.
    func missingTiles(
        for fragment: Fragment, key: BlockKey, grid: TextTileGrid, window: CGRect, identity: CodeBodyRasterIdentity? = nil
    ) -> [Int] {
        Self.demandedTiles(of: grid, fragment: fragment, window: window).filter {
            tileBitmap(key, $0, grid: grid, identity: identity) == nil
        }
    }

    /// Chunks for the demanded tiles, with one blank spacer above and below so the stack keeps
    /// the block's full height. Without a `window`, only tiles already resident are shown.
    /// Resident tiles outside the window are demoted, so a long paragraph keeps a bounded set.
    func tiledContent(
        key: BlockKey, grid: TextTileGrid, canvasWidth: CGFloat, window: (fragment: Fragment, rect: CGRect)?,
        identity: CodeBodyRasterIdentity? = nil
    ) -> CodeBodyLayerContent {
        let demand: Range<Int>
        if let window {
            demand = Self.demandedTiles(of: grid, fragment: window.fragment, window: window.rect)
            visibleBlockStore.demoteTiles(of: key, outside: demand, to: frozenBitmapStore)
        } else {
            let resident = visibleBlockStore.residentTileIndices(of: key).filter { $0 < grid.count }
            demand = (resident.first ?? 0)..<((resident.last ?? -1) + 1)
        }
        var chunks: [CodeBodyChunk] = []
        if let first = demand.first, first > 0 {
            chunks.append(CodeBodyChunk(image: nil, size: CGSize(width: canvasWidth, height: CGFloat(first) * grid.pointHeight)))
        }
        for k in demand {
            let image = tileBitmap(key, k, grid: grid, identity: identity)
            let width = image.map { CGFloat($0.width) / grid.scale } ?? canvasWidth
            chunks.append(CodeBodyChunk(image: image, size: CGSize(width: width, height: grid.bandHeight(ofTile: k))))
        }
        if let last = demand.last, last + 1 < grid.count {
            let top = CGFloat(last + 1) * grid.pointHeight
            chunks.append(CodeBodyChunk(image: nil, size: CGSize(width: canvasWidth, height: grid.blockHeight - top)))
        }
        return CodeBodyLayerContent(
            chunks: chunks, tailImage: nil, tailSize: .zero,
            sealedSize: CGSize(width: canvasWidth, height: grid.blockHeight)
        )
    }
}
#endif
