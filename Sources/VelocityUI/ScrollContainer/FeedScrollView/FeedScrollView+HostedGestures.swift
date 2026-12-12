// FeedScrollView+HostedGestures.swift

#if canImport(UIKit)
import UIKit

/// Which recognizer gets a drag that starts on a hosted view.
enum HostedDragOwner: Equatable {
    case feed
    case hosted
}

extension FeedScrollView {

    /// Pure drag policy. Multi-finger and mostly horizontal drags go to the hosted view; a
    /// vertical one goes to the feed, unless the node asked for `.inner` and its own scroll view
    /// can still move that way (so at its edge the feed takes over).
    nonisolated static func hostedDragOwner(
        policy: HostedVerticalScroll, translation: CGPoint, touches: Int,
        inner: (canScrollTowardTop: Bool, canScrollTowardBottom: Bool)?,
        slotHeight: CGFloat, viewportHeight: CGFloat
    ) -> HostedDragOwner {
        if touches >= 2 { return .hosted }
        if abs(translation.x) > abs(translation.y) { return .hosted }
        guard policy == .inner, slotHeight <= viewportHeight, let inner else { return .feed }
        // A finger moving down reveals content above.
        let canScroll = translation.y > 0 ? inner.canScrollTowardTop : inner.canScrollTowardBottom
        return canScroll ? .hosted : .feed
    }

    /// The hosted view under `point` (feed content space), in the feed or in a shelf card.
    func hostedViewHit(at point: CGPoint) -> (view: UIView, verticalScroll: HostedVerticalScroll)? {
        if let hit = hostedViews.hostedView(at: point) { return hit }
        for host in shelves.hosts.values where host.frame.contains(point) {
            guard let surface = host.controller.surface,
                  let hit = host.controller.hostedView(atSurfacePoint: convert(point, to: surface)) else { continue }
            // Horizontal drags in a shelf card belong to the shelf, never to the inner view.
            return (hit.view, .feed)
        }
        return nil
    }

    /// Feed pan begin check for a drag that starts on a hosted view.
    func hostedPanAllowsFeed() -> Bool {
        let pan = panGestureRecognizer
        guard let hit = hostedViewHit(at: pan.location(in: self)) else { return true }
        let owner = Self.hostedDragOwner(
            policy: hit.verticalScroll, translation: pan.translation(in: self),
            touches: pan.numberOfTouches, inner: Self.innerScrollState(in: hit.view),
            slotHeight: hit.view.frame.height, viewportHeight: bounds.height)
        return owner == .feed
    }

    /// A pan inside a hosted view waits for the feed pan to decide, so a vertical drag can never
    /// be taken by the view's own pan first.
    func feedPanMustWait(for other: UIGestureRecognizer) -> Bool {
        guard other is UIPanGestureRecognizer, let view = other.view else { return false }
        if hostedViews.isInsideHostedView(view) { return true }
        return shelves.hosts.values.contains { $0.controller.hostedViews.isInsideHostedView(view) }
    }

    /// The first scroll view in a hosted view's tree and which ways it can still move.
    static func innerScrollState(in view: UIView) -> (canScrollTowardTop: Bool, canScrollTowardBottom: Bool)? {
        var queue: [UIView] = [view]
        while !queue.isEmpty {
            let v = queue.removeFirst()
            if let scroll = v as? UIScrollView {
                let top = -scroll.adjustedContentInset.top
                let bottom = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
                return (scroll.contentOffset.y > top + 0.5, scroll.contentOffset.y < bottom - 0.5)
            }
            queue.append(contentsOf: v.subviews)
        }
        return nil
    }
}
#endif
