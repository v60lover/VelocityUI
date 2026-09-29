// FeedScrollView+CodeBodyTiles.swift

#if canImport(UIKit)
import UIKit

extension FeedScrollView {
    /// Seal handler for a tall code body: stores only the tiles near the viewport as resident
    /// tiles and returns tile content in place of the chunk list. Other tiles are drawn on demand.
    func sealTallCodeBody(
        itemID: AnyHashable, fragmentID: Int, key: BlockKey,
        identity: CodeBodyRasterIdentity, content: CodeBodyLayerContent
    ) -> CodeBodyLayerContent {
        let scale = max(1, traitCollection.displayScale)
        guard let grid = TextTileGrid(blockHeight: content.totalSize.height, scale: scale) else { return content }
        var window: (fragment: Fragment, rect: CGRect)?
        if let index = tables.firstIndex(where: { $0.itemID == itemID }), resolvedFrames.indices.contains(index),
           let previous = workingRange.entry(at: index)?.fragments.first(where: { $0.id == fragmentID }) {
            let frame = CGRect(origin: previous.frame.origin, size: CGSize(width: content.totalSize.width, height: grid.blockHeight))
            window = (Fragment(id: fragmentID, blockID: previous.blockID, content: previous.content, frame: frame), codeTileViewport(for: resolvedFrames[index]))
        }
        if let window {
            for k in MediaDispatcher.demandedTiles(of: grid, fragment: window.fragment, window: window.rect) {
                guard let tile = CodeBodyTileComposer.composeTile(k, grid: grid, content: content) else { continue }
                environment.visibleBlockStore.store(
                    tile, size: textBitmapPointSize(tile, scale: scale), for: key.tile(k), codeBodyIdentity: identity
                )
            }
        }
        return mediaDispatcher.tiledContent(
            key: key, grid: grid, canvasWidth: content.totalSize.width, window: window, identity: identity
        )
    }
}
#endif
