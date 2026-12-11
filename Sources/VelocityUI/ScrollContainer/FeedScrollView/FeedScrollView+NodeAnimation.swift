// FeedScrollView+NodeAnimation.swift

#if canImport(UIKit)
import UIKit

extension FeedScrollView {
    /// Hands a mounted cell's current table to the animation player.
    func syncNodeAnimations(in cell: RenderCell, at index: Int) {
        guard index < tables.count else { return }
        let table = tables[index]
        // Mid-reconcile a cell can still show another item; its trigger must not play here.
        guard table.animations != nil, cell.currentItemID == table.itemID else { return }
        environment.nodeAnimations.sync(cell: cell, table: table)
    }

    func syncVisibleNodeAnimations() {
        for (index, cell) in visibleCells { syncNodeAnimations(in: cell, at: index) }
    }
}
#endif
