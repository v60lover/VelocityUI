// ZoomAnimator.swift

#if canImport(UIKit)
import UIKit

/// What the zoom animator needs from the source feed and the detail for one item.
@MainActor
struct ZoomTarget {
    /// The source cell in window coordinates, or `nil` when it is not on screen.
    let frame: () -> CGRect?
    /// Scrolls the source so the cell is on screen; a no-op when the item is gone.
    let reveal: () -> Void
    let setHidden: (Bool) -> Void
    /// Where the detail shows the photo, in the given view's coordinates, or `nil` when it has not said.
    let hero: (UIView) -> CGRect?
    /// Runs once the detail is laid out, before the open reads `hero` (e.g. to scroll a
    /// destination feed to the item).
    var prepareOpen: () -> Void = {}
    /// Runs when a close or a dismiss drag starts, before `frame`/`hero` are read (e.g. to pick
    /// the item a destination feed shows now).
    var prepareClose: () -> Void = {}
}

/// Grows the detail out of the source cell (open) and shrinks it back into it (close).
///
/// The detail rides inside a clipping card. The card's frame moves between the cell rect and
/// the screen, and the detail is placed so that at the cell end the card shows exactly the
/// cell's crop of the photo (`ZoomGeometry.placement`). The card is the one clipping view the
/// architecture rules allow; it lives only for the flight.
@MainActor
final class ZoomAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    enum Direction { case open, close }

    static let duration: TimeInterval = 0.35
    /// The Reduce Motion crossfade: shorter, since nothing travels.
    static let fadeDuration: TimeInterval = 0.2
    nonisolated static let dimAlpha: CGFloat = 0.6

    let direction: Direction
    private let target: ZoomTarget
    /// Feed dim at the start of a close: full after a back tap, less after a drag.
    private let startDim: CGFloat
    /// Reduce Motion: a crossfade in place of the flight.
    private let fades: Bool
    private let onFinish: (Bool) -> Void

    init(direction: Direction, target: ZoomTarget, startDim: CGFloat = ZoomAnimator.dimAlpha,
         reduceMotion: Bool = UIAccessibility.isReduceMotionEnabled,
         onFinish: @escaping (Bool) -> Void = { _ in }) {
        self.direction = direction
        self.target = target
        self.startDim = startDim
        self.fades = reduceMotion
        self.onFinish = onFinish
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        fades ? Self.fadeDuration : Self.duration
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        switch direction {
        case .open: open(transitionContext)
        case .close: close(transitionContext)
        }
    }

    private func open(_ context: UIViewControllerContextTransitioning) {
        let container = context.containerView
        guard let toVC = context.viewController(forKey: .to),
              let toView = context.view(forKey: .to) ?? toVC.view else {
            finish(context, unhide: false)
            return
        }
        let full = context.finalFrame(for: toVC)
        toView.frame = full
        let dim = makeDim(in: container, alpha: 0)
        container.addSubview(toView)
        // Lays the detail out now so its hero view reports where the photo goes.
        toView.layoutIfNeeded()
        target.prepareOpen()
        let photo = photoRect(in: toView)
        let sourceRect = target.frame().map { container.convert($0, from: nil) }
        target.setHidden(true)

        guard !fades, let source = sourceRect, source.width > 0, source.height > 0 else {
            toView.alpha = 0
            if !fades { toView.transform = CGAffineTransform(scaleX: 0.92, y: 0.92) }
            run(in: container, animations: {
                toView.alpha = 1
                toView.transform = .identity
                dim.alpha = Self.dimAlpha
            }, completion: {
                toView.frame = container.bounds
                dim.removeFromSuperview()
                self.finish(context, unhide: false)
            })
            return
        }

        let card = makeCard(frame: source, in: container)
        card.addSubview(toView)
        place(toView, showing: photo, in: source.size)
        run(in: container, animations: {
            card.frame = full
            toView.transform = .identity
            toView.center = CGPoint(x: full.width / 2, y: full.height / 2)
            dim.alpha = Self.dimAlpha
        }, completion: {
            toView.transform = .identity
            container.addSubview(toView)
            // The container's bounds, not `full`: a rotation may have snapped the flight to its end.
            toView.frame = container.bounds
            card.removeFromSuperview()
            dim.removeFromSuperview()
            self.finish(context, unhide: false)
        })
    }

    private func close(_ context: UIViewControllerContextTransitioning) {
        let container = context.containerView
        guard let fromVC = context.viewController(forKey: .from),
              let fromView = context.view(forKey: .from) ?? fromVC.view else {
            finish(context, unhide: true)
            return
        }
        target.prepareClose()
        // A drag may have moved and shrunk the detail; its frame is then the on-screen rect.
        let visual = fromView.frame
        let size = fromView.bounds.size
        let photo = photoRect(in: fromView)
        let dim = makeDim(in: container, alpha: startDim)
        let destinationRect = destinationFrame().map { container.convert($0, from: nil) }

        guard !fades, let destination = destinationRect, destination.width > 0, destination.height > 0 else {
            container.bringSubviewToFront(fromView)
            let fades = self.fades
            run(in: container, animations: {
                fromView.alpha = 0
                if !fades { fromView.transform = fromView.transform.scaledBy(x: 0.92, y: 0.92) }
                dim.alpha = 0
            }, completion: {
                dim.removeFromSuperview()
                self.finish(context, unhide: true, removing: fromView)
            })
            return
        }

        let card = makeCard(frame: visual, in: container)
        card.addSubview(fromView)
        let startScale = size.width > 0 ? visual.width / size.width : 1
        fromView.transform = CGAffineTransform(scaleX: startScale, y: startScale)
        fromView.center = CGPoint(x: visual.width / 2, y: visual.height / 2)
        let end = ZoomGeometry.placement(photo: photo, cardSize: destination.size, viewSize: size)
        run(in: container, animations: {
            card.frame = destination
            fromView.transform = CGAffineTransform(scaleX: end.scale, y: end.scale)
            fromView.center = end.center
            dim.alpha = 0
        }, completion: {
            dim.removeFromSuperview()
            // Unhide under the card, then drop it: at this point the card shows the cell's crop.
            self.finish(context, unhide: true, removing: fromView)
            card.removeFromSuperview()
        })
    }

    /// The cell to close into, scrolling the feed to it first when it is off screen (the detail
    /// may have moved on to an item the feed never showed).
    private func destinationFrame() -> CGRect? {
        if let frame = target.frame() { return frame }
        target.reveal()
        return target.frame()
    }

    /// The detail's photo rect in `view`'s coordinates, or a full-width square at its center when
    /// the detail has not marked one with `zoomHero()`.
    private func photoRect(in view: UIView) -> CGRect {
        if let hero = target.hero(view), hero.width > 0, hero.height > 0 { return hero }
        return ZoomGeometry.inscribed(aspect: 1, in: view.bounds)
    }

    private func place(_ view: UIView, showing photo: CGRect, in cardSize: CGSize) {
        let start = ZoomGeometry.placement(photo: photo, cardSize: cardSize, viewSize: view.bounds.size)
        view.transform = CGAffineTransform(scaleX: start.scale, y: start.scale)
        view.center = start.center
    }

    private func finish(_ context: UIViewControllerContextTransitioning, unhide: Bool, removing view: UIView? = nil) {
        let completed = !context.transitionWasCancelled
        if completed, unhide { target.setHidden(false) }
        if completed { view?.removeFromSuperview() }
        context.completeTransition(completed)
        onFinish(completed)
    }

    /// Runs the flight. If `container` changes size meanwhile (a rotation), the flight jumps to its
    /// end at once, so the completion still unhides the cell and drops the card.
    private func run(in container: UIView, animations: @escaping () -> Void, completion: @escaping () -> Void) {
        let animator = UIViewPropertyAnimator(duration: fades ? Self.fadeDuration : Self.duration, dampingRatio: 1)
        let watcher = ZoomSizeWatcher(in: container) { [weak animator] in
            guard let animator, animator.state == .active else { return }
            animator.stopAnimation(false)
            animator.finishAnimation(at: .end)
        }
        animator.addAnimations(animations)
        animator.addCompletion { _ in
            watcher.removeFromSuperview()
            completion()
        }
        animator.startAnimation()
    }

    private func makeDim(in container: UIView, alpha: CGFloat) -> UIView {
        let dim = UIView(frame: container.bounds)
        dim.backgroundColor = .black
        dim.alpha = alpha
        dim.isUserInteractionEnabled = false
        dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.insertSubview(dim, at: 0)
        return dim
    }

    /// The transition-only clipping view (the rules' zoom-card exception).
    private func makeCard(frame: CGRect, in container: UIView) -> UIView {
        let card = UIView(frame: frame)
        card.clipsToBounds = true
        card.isUserInteractionEnabled = false
        container.addSubview(card)
        return card
    }
}
#endif
