// FeedScrollView+ScrollAnchor.swift

#if canImport(UIKit)
import UIKit

/// A visible item that must keep its screen position across an items change.
struct ScrollAnchor {
    let nextIdx: Int
    let minY: CGFloat
}

extension FeedScrollView {

    /// The topmost visible item that survives `changeSet`, with its current position. Nil while
    /// resting at the top edge, where new items above should show (pull-to-refresh), and while
    /// tail-follow owns the offset.
    func captureScrollAnchor(for changeSet: ChangeSet) -> ScrollAnchor? {
        guard tailFollowMode == .off, contentOffset.y > -adjustedContentInset.top + 0.5,
              !visibleCells.isEmpty else { return nil }
        var nextByPrev: [Int: Int] = [:]
        for s in changeSet.survived { nextByPrev[s.prevIdx] = s.nextIdx }
        for e in changeSet.layoutChanged { nextByPrev[e.prevIdx] = e.nextIdx }
        for e in changeSet.appearanceChanged { nextByPrev[e.prevIdx] = e.nextIdx }
        for e in changeSet.mediaChanged { nextByPrev[e.prevIdx] = e.nextIdx }
        let visibleTop = contentOffset.y + adjustedContentInset.top
        for prevIdx in visibleCells.keys.sorted() where prevIdx < resolvedFrames.count {
            let frame = resolvedFrames[prevIdx]
            guard frame.maxY > visibleTop, let nextIdx = nextByPrev[prevIdx] else { continue }
            return ScrollAnchor(nextIdx: nextIdx, minY: frame.minY)
        }
        return nil
    }

    /// Scrolls by however far the anchor moved, so it stays where the user saw it. Call once
    /// frames and content size are final for the change.
    func restoreScrollAnchor(_ anchor: ScrollAnchor?) {
        guard let anchor, anchor.nextIdx < resolvedFrames.count else { return }
        let delta = resolvedFrames[anchor.nextIdx].minY - anchor.minY
        guard abs(delta) > 0.01 else { return }
        contentOffset.y += delta
    }

    /// True when `frame` lies wholly above the visible top, so a height change there must move
    /// the offset with it instead of pushing the visible content.
    func isAboveViewport(_ frame: CGRect) -> Bool {
        tailFollowMode == .off && frame.maxY <= contentOffset.y + adjustedContentInset.top
    }
}
#endif
