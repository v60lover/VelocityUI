// ZoomDismissGesture.swift

#if canImport(UIKit)
import UIKit

/// Drag-to-dismiss on a zoom-presented detail. While the finger is down the detail follows it
/// (`ZoomDrag`) over a dimmed feed; on release it either hands off to the close transition or
/// springs back.
///
/// A drag starts only rightward or downward, and only when no scroll view under the finger can
/// still scroll that way, so the detail's own scrolling and paging keep working.
@MainActor
final class ZoomDismissGesture: NSObject, UIGestureRecognizerDelegate {
    private weak var view: UIView?
    private let pan = UIPanGestureRecognizer()
    private var dim: UIView?
    private weak var touchedView: UIView?
    private var watcher: ZoomSizeWatcher?
    /// Read at each drag start: Reduce Motion moves the detail without shrinking it.
    private var scales = true
    private let canBegin: () -> Bool
    /// Asked to close the detail; receives the dim alpha the close should start from.
    private let onClose: (CGFloat) -> Void
    /// Called when a drag starts, before the detail first moves.
    var onBegin: (() -> Void)?

    init(view: UIView, canBegin: @escaping () -> Bool, onClose: @escaping (CGFloat) -> Void) {
        self.view = view
        self.canBegin = canBegin
        self.onClose = onClose
        super.init()
        pan.addTarget(self, action: #selector(handle(_:)))
        pan.delegate = self
        view.addGestureRecognizer(pan)
    }

    @objc private func handle(_ pan: UIPanGestureRecognizer) {
        guard let view, let container = view.superview else { return }
        let width = container.bounds.width
        let translation = pan.translation(in: container)
        switch pan.state {
        case .began:
            onBegin?()
            scales = !UIAccessibility.isReduceMotionEnabled
            dim = makeDim(below: view, in: container)
            watcher = ZoomSizeWatcher(in: container) { [weak self] in self?.snapBackForResize() }
            fallthrough
        case .changed:
            view.transform = ZoomDrag.transform(translation, width: width, scales: scales)
            dim?.alpha = ZoomDrag.dim(progress: ZoomDrag.progress(translation, width: width))
        case .ended where ZoomDrag.shouldClose(
            translation: translation, velocity: pan.velocity(in: container), width: width):
            let alpha = dim?.alpha ?? ZoomAnimator.dimAlpha
            // The close transition draws its own dim from this alpha.
            dim?.removeFromSuperview()
            dim = nil
            dropWatcher()
            onClose(alpha)
        case .ended, .cancelled, .failed:
            springBack(view)
        default:
            break
        }
    }

    /// The screen changed size mid-drag: the drag's geometry is stale, so the detail snaps back
    /// to full screen at once and the drag ends.
    private func snapBackForResize() {
        guard let view, let container = view.superview else { return }
        dropWatcher()
        dim?.removeFromSuperview()
        dim = nil
        view.transform = .identity
        view.frame = container.bounds
        // Ends this drag: the handler sees .cancelled, with nothing left to spring back.
        pan.isEnabled = false
        pan.isEnabled = true
    }

    private func dropWatcher() {
        watcher?.removeFromSuperview()
        watcher = nil
    }

    private func springBack(_ view: UIView) {
        dropWatcher()
        let dim = self.dim
        self.dim = nil
        let animator = UIViewPropertyAnimator(duration: ZoomAnimator.duration, dampingRatio: 0.85)
        animator.addAnimations {
            view.transform = .identity
            dim?.alpha = ZoomAnimator.dimAlpha
        }
        animator.addCompletion { _ in dim?.removeFromSuperview() }
        animator.startAnimation()
    }

    private func makeDim(below view: UIView, in container: UIView) -> UIView {
        let dim = UIView(frame: container.bounds)
        dim.backgroundColor = .black
        dim.isUserInteractionEnabled = false
        dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.insertSubview(dim, belowSubview: view)
        return dim
    }

    // MARK: UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touchedView = touch.view
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard canBegin(), let view else { return false }
        let velocity = pan.velocity(in: view)
        if velocity.x > abs(velocity.y) {
            return scrollViews(under: view).allSatisfy { !canScroll($0, towardLeading: true) }
        }
        if velocity.y > abs(velocity.x) {
            return scrollViews(under: view).allSatisfy { !canScroll($0, towardLeading: false) }
        }
        return false
    }

    /// Scroll pans under the finger wait for this one to fail, so a drag that qualifies wins.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        other.view is UIScrollView && other is UIPanGestureRecognizer
    }

    private func scrollViews(under root: UIView) -> [UIScrollView] {
        var result: [UIScrollView] = []
        var current = touchedView
        while let node = current, node !== root {
            if let scroll = node as? UIScrollView { result.append(scroll) }
            current = node.superview
        }
        return result
    }

    /// Whether `scroll` still has content before its leading edge (horizontal) or top (vertical).
    private func canScroll(_ scroll: UIScrollView, towardLeading horizontal: Bool) -> Bool {
        let inset = scroll.adjustedContentInset
        if horizontal {
            return scroll.contentSize.width + inset.left + inset.right > scroll.bounds.width + 0.5
                && scroll.contentOffset.x > -inset.left + 0.5
        }
        return scroll.contentSize.height + inset.top + inset.bottom > scroll.bounds.height + 0.5
            && scroll.contentOffset.y > -inset.top + 0.5
    }
}
#endif
