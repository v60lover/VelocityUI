// ShelfScrollSurface+Snap.swift

#if canImport(UIKit)
import UIKit

extension ShelfScrollSurface {
    struct Snap: Equatable {
        var mode: ShelfSnap = .continuous
        var cardWidth: CGFloat = 0
        var spacing: CGFloat = 0
    }

    /// Applies a shelf's snap mode. `.continuous` keeps UIKit's default deceleration; the snapping
    /// modes use `.fast` so the rest point is reached quickly.
    func applySnap(_ mode: ShelfSnap, cardWidth: CGFloat, spacing: CGFloat) {
        snap = Snap(mode: mode, cardWidth: cardWidth, spacing: spacing)
        decelerationRate = mode == .continuous ? .normal : .fast
    }

    /// Redirects the deceleration end point to a snap stop.
    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView, withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        guard snap.mode != .continuous else { return }
        targetContentOffset.pointee.x = ShelfSnapTarget.target(
            proposed: targetContentOffset.pointee.x, current: contentOffset.x, velocityX: velocity.x,
            mode: snap.mode, cardWidth: snap.cardWidth, spacing: snap.spacing,
            viewportWidth: bounds.width, maxOffset: maxOffsetX)
    }
}
#endif
