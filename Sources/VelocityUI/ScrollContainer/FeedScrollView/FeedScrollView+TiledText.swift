// FeedScrollView+TiledText.swift

#if canImport(UIKit)
import UIKit

extension FeedScrollView {
    /// Height of an unchanged, already-sealed paragraph that is kept as tiles, taken from its
    /// previous fragment. `nil` when the paragraph is short enough to be one bitmap.
    /// Adds the tile content of every tall paragraph in `fragments` that the block diff did not
    /// already deliver (an unchanged sealed paragraph), so it repaints in the same pass.
    func mergingTiledContent(
        into codeMap: [Int: CodeBodyLayerContent], fragments: [Fragment], table: NodeTable, index: Int
    ) -> [Int: CodeBodyLayerContent] {
        let scale = max(1, traitCollection.displayScale)
        let tiled = fragments.filter { codeMap[$0.id] == nil && MediaDispatcher.tileGrid(for: $0, scale: scale) != nil }
        guard !tiled.isEmpty else { return codeMap }
        let extra = buildCodeBodyContentMap(for: tiled, table: table, ordinals: table.leafOrdinals(), index: index)
        return codeMap.merging(extra) { existing, _ in existing }
    }

    func tiledSealedHeight(for block: Block, _ previous: Fragment?, scale: CGFloat) -> CGFloat? {
        guard let previous, MediaDispatcher.tileGrid(for: previous, scale: scale) != nil else { return nil }
        return previous.frame.height
    }
}
#endif
