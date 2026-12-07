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
    private(set) var contentLayer: CALayer?

    init() {
        super.init(frame: .zero)
        delegate = self
        configureForNesting()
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
        detachContentLayer()
        layer.removeAllAnimations()
        setContentOffset(.zero, animated: false)
        contentSize = .zero
        bounds = .zero
    }

    /// Horizontal-dominant only; a vertical-dominant drag fails and the outer feed scrolls.
    nonisolated static func shouldBeginPan(velocity: CGPoint) -> Bool {
        abs(velocity.x) > abs(velocity.y)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer {
            guard Self.shouldBeginPan(velocity: panGestureRecognizer.velocity(in: self)) else { return false }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        onScroll?(contentOffset.x)
    }
}
#endif
