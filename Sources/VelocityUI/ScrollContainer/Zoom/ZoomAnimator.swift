// ZoomAnimator.swift

#if canImport(UIKit)
import UIKit

/// What the zoom animator needs from the source feed and the detail for one item.
@MainActor
struct ZoomTarget {
    /// The source cell in window coordinates, or `nil` when it is not on screen.
    let frame: () -> CGRect?
    let snapshot: () -> CGImage?
    let setHidden: (Bool) -> Void
    /// Where the detail shows the photo, in the given view's coordinates, or `nil` when it has not said.
    let hero: (UIView) -> CGRect?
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
    nonisolated static let dimAlpha: CGFloat = 0.6
    /// How long the cell image stays over the detail's photo after the open, in case the
    /// detail's own photo is still loading.
    static let handoffDuration: TimeInterval = 0.2

    let direction: Direction
    private let target: ZoomTarget
    /// Feed dim at the start of a close: full after a back tap, less after a drag.
    private let startDim: CGFloat
    private let onFinish: (Bool) -> Void

    init(direction: Direction, target: ZoomTarget, startDim: CGFloat = ZoomAnimator.dimAlpha,
         onFinish: @escaping (Bool) -> Void = { _ in }) {
        self.direction = direction
        self.target = target
        self.startDim = startDim
        self.onFinish = onFinish
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        Self.duration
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
        let photo = photoRect(in: toView)
        let sourceRect = target.frame().map { container.convert($0, from: nil) }
        target.setHidden(true)

        guard let source = sourceRect, source.width > 0, source.height > 0 else {
            toView.alpha = 0
            toView.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
            run(animations: {
                toView.alpha = 1
                toView.transform = .identity
                dim.alpha = Self.dimAlpha
            }, completion: { dim.removeFromSuperview(); self.finish(context, unhide: false) })
            return
        }

        let card = makeCard(frame: source, in: container)
        card.addSubview(toView)
        place(toView, showing: photo, in: source.size)
        let cover = makeCover(over: photo, aspect: source.width / source.height, in: toView)
        run(animations: {
            card.frame = full
            toView.transform = .identity
            toView.center = CGPoint(x: full.width / 2, y: full.height / 2)
            dim.alpha = Self.dimAlpha
        }, completion: {
            toView.frame = full
            container.addSubview(toView)
            card.removeFromSuperview()
            dim.removeFromSuperview()
            self.finish(context, unhide: false)
            UIView.animate(withDuration: Self.handoffDuration, animations: { cover?.alpha = 0 },
                           completion: { _ in cover?.removeFromSuperview() })
        })
    }

    private func close(_ context: UIViewControllerContextTransitioning) {
        let container = context.containerView
        guard let fromVC = context.viewController(forKey: .from),
              let fromView = context.view(forKey: .from) ?? fromVC.view else {
            finish(context, unhide: true)
            return
        }
        // A drag may have moved and shrunk the detail; its frame is then the on-screen rect.
        let visual = fromView.frame
        let size = fromView.bounds.size
        let photo = photoRect(in: fromView)
        let dim = makeDim(in: container, alpha: startDim)
        let destinationRect = target.frame().map { container.convert($0, from: nil) }

        guard let destination = destinationRect, destination.width > 0, destination.height > 0 else {
            container.bringSubviewToFront(fromView)
            run(animations: {
                fromView.alpha = 0
                fromView.transform = fromView.transform.scaledBy(x: 0.92, y: 0.92)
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
        run(animations: {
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

    private func run(animations: @escaping () -> Void, completion: @escaping () -> Void) {
        let animator = UIViewPropertyAnimator(duration: Self.duration, dampingRatio: 1)
        animator.addAnimations(animations)
        animator.addCompletion { _ in completion() }
        animator.startAnimation()
    }

    private func makeDim(in container: UIView, alpha: CGFloat) -> UIView {
        let dim = UIView(frame: container.bounds)
        dim.backgroundColor = .black
        dim.alpha = alpha
        dim.isUserInteractionEnabled = false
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

    /// The cell image laid over the matching part of the detail's photo, so the open starts as an
    /// exact copy of the cell even while the detail's own photo is loading. `nil` without an image.
    private func makeCover(over photo: CGRect, aspect: CGFloat, in view: UIView) -> UIImageView? {
        guard let image = target.snapshot() else { return nil }
        let cover = UIImageView(image: UIImage(cgImage: ZoomGeometry.centerCrop(image, toAspect: aspect)))
        cover.contentMode = .scaleToFill
        cover.isUserInteractionEnabled = false
        cover.frame = ZoomGeometry.inscribed(aspect: aspect, in: photo)
        view.addSubview(cover)
        return cover
    }
}
#endif
