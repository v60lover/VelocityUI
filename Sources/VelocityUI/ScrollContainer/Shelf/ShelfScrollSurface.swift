// ShelfScrollSurface.swift

#if canImport(UIKit)
import UIKit

/// A `UIScrollView` used only as horizontal physics and clipping for one shelf. Card content is
/// plain `CALayer`s the controller positions in content coordinates under `contentLayer`.
/// Pooled: `reset()` returns it to a state that carries nothing from the previous shelf.
@MainActor
final class ShelfScrollSurface: UIScrollView, UIScrollViewDelegate {
    /// Called on every offset change with the new `contentOffset.x`. Cleared by `reset()`.
    var onScroll: ((CGFloat) -> Void)?
    /// Called with a tap location in the superview's (feed content) space. Cleared by `reset()`.
    var onTap: ((CGPoint) -> Void)?
    /// True from the start of a drag until its deceleration ends. Cleared by `reset()`.
    var onInteractionChange: ((Bool) -> Void)?
    private(set) var contentLayer: CALayer?
    private(set) var tapRecognizer: UITapGestureRecognizer?
    /// UIKit clears `isDecelerating` on touch-down, before the pan's begin check runs.
    private var decelerationInterrupted = false
    /// True when a point (surface content space) is on a hosted view. Cleared by `reset()`.
    var hostedViewAt: ((CGPoint) -> Bool)?
    /// True when a view is a hosted view of this shelf or inside one. Cleared by `reset()`.
    var containsHostedView: ((UIView) -> Bool)?
    /// Snap config for the current shelf. Cleared by `reset()`.
    var snap = Snap()

    init() {
        super.init(frame: .zero)
        delegate = self
        configureForNesting()
        installTapRecognizer()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Vertical drags must reach the outer feed: no vertical content, no vertical bounce, and the
    /// pan only begins for a horizontal-dominant gesture. See `shouldBeginPan(velocity:)`.
    private func configureForNesting() {
        alwaysBounceVertical = false
        alwaysBounceHorizontal = true
        isDirectionalLockEnabled = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        scrollsToTop = false
        bounces = true
    }

    /// Observes taps without owning the touch: no cancellation, no delays, so the pan is untouched.
    private func installTapRecognizer() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        addGestureRecognizer(tap)
        tapRecognizer = tap
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard let superview else { return }
        onTap?(gesture.location(in: superview))
    }

    /// Largest legal `contentOffset.x`. UIKit does not clamp programmatic offsets.
    var maxOffsetX: CGFloat { max(0, contentSize.width - bounds.width) }

    /// Sizes the surface for one shelf. Content height always equals the viewport height, so the
    /// surface can never scroll vertically.
    func configure(viewport: CGSize, contentWidth: CGFloat, restoredOffsetX: CGFloat) {
        bounds.size = viewport
        contentSize = CGSize(width: max(contentWidth, 0), height: viewport.height)
        setOffsetX(restoredOffsetX)
    }

    /// Updates the content width (growing shelf) and re-clamps the current offset.
    func setContentWidth(_ width: CGFloat) {
        contentSize = CGSize(width: max(width, 0), height: bounds.height)
        if contentOffset.x > maxOffsetX { setOffsetX(contentOffset.x) }
    }

    /// Clamped programmatic offset; no animation.
    func setOffsetX(_ x: CGFloat) {
        let clamped = min(max(x, 0), maxOffsetX)
        if contentOffset.x != clamped || contentOffset.y != 0 {
            setContentOffset(CGPoint(x: clamped, y: 0), animated: false)
        }
    }

    /// Hangs the controller's card container under this surface so it scrolls and clips with it.
    func attach(contentLayer layer: CALayer) {
        detachContentLayer()
        contentLayer = layer
        self.layer.addSublayer(layer)
    }

    private func detachContentLayer() {
        contentLayer?.removeFromSuperlayer()
        contentLayer = nil
    }

    /// Clears everything shelf-specific. The callback is cleared first so the offset reset does
    /// not report a scroll to the previous owner. The saved offset lives in the residency layer.
    func reset() {
        onScroll = nil
        onTap = nil
        onInteractionChange = nil
        hostedViewAt = nil
        containsHostedView = nil
        decelerationInterrupted = false
        applySnap(.continuous, cardWidth: 0, spacing: 0)
        detachContentLayer()
        layer.removeAllAnimations()
        setContentOffset(.zero, animated: false)
        contentSize = .zero
        bounds = .zero
    }

    /// Horizontal-dominant only; a vertical-dominant drag fails and the outer feed scrolls.
    /// A zero velocity falls back to translation; with both zero (touch-down on a decelerating
    /// shelf) the pan may begin only if the shelf was decelerating.
    nonisolated static func shouldBeginPan(
        velocity: CGPoint, translation: CGPoint = .zero, isDecelerating: Bool = false
    ) -> Bool {
        if velocity != .zero { return abs(velocity.x) > abs(velocity.y) }
        if translation != .zero { return abs(translation.x) > abs(translation.y) }
        return isDecelerating
    }

    /// While the shelf is scrolled away from its start, a screen-edge pan must wait for the shelf
    /// pan to fail, so a swipe back scrolls the shelf instead of triggering a host back gesture.
    nonisolated static func shelfPanBlocksEdgePan(otherIsScreenEdgePan: Bool, offsetX: CGFloat) -> Bool {
        otherIsScreenEdgePan && offsetX > 0
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer {
            let pan = panGestureRecognizer
            // Two fingers on a hosted view (pinch, two-finger pan) belong to that view.
            if pan.numberOfTouches >= 2, hostedViewAt?(pan.location(in: self)) == true { return false }
            guard Self.shouldBeginPan(
                velocity: pan.velocity(in: self),
                translation: pan.translation(in: self),
                isDecelerating: isDecelerating || decelerationInterrupted
            ) else { return false }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    /// UIScrollView is its pan's delegate; this method is not in its Swift interface, so it is
    /// declared here without `override` and there is no super implementation to defer to.
    @objc func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        guard gestureRecognizer === panGestureRecognizer else { return false }
        if other is UIPanGestureRecognizer, let view = other.view, containsHostedView?(view) == true { return true }
        return Self.shelfPanBlocksEdgePan(otherIsScreenEdgePan: other is UIScreenEdgePanGestureRecognizer,
                                          offsetX: contentOffset.x)
    }

    func scrollViewWillBeginDecelerating(_ scrollView: UIScrollView) {
        decelerationInterrupted = true
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        decelerationInterrupted = false
        onInteractionChange?(true)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { onInteractionChange?(false) }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        onInteractionChange?(false)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        onScroll?(contentOffset.x)
    }
}
#endif
