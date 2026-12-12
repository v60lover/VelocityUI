// FeedScrollView+FrameProbe.swift

#if canImport(UIKit)
import UIKit

extension FeedScrollView {
    /// Content-space top edge of every mounted cell, keyed by item index. Lets a benchmark
    /// see on-screen rows move frame by frame, the same way it reads a collection view's cells.
    @_spi(Diagnostics) public func debugMountedItemTops() -> [Int: CGFloat] {
        visibleCells.mapValues { $0.layer.frame.minY }
    }
}
#endif
