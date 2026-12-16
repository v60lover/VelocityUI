// ZoomTransitionDriver.swift

#if canImport(UIKit)
import UIKit

/// Transitioning delegate of one zoom-presented detail. UIKit holds a transitioning delegate
/// weakly, so whoever presents keeps this alive until `onDismissed`.
@MainActor
final class ZoomTransitionDriver: NSObject, UIViewControllerTransitioningDelegate {
    let target: ZoomTarget
    /// Called once the close animation has finished and the detail is gone.
    var onDismissed: (() -> Void)?
    /// Dim alpha for the next close to start from; set when a drag hands off to it.
    var closeStartDim: CGFloat?
    let reduceMotion: () -> Bool

    init(target: ZoomTarget, reduceMotion: @escaping () -> Bool) {
        self.target = target
        self.reduceMotion = reduceMotion
    }

    func animationController(
        forPresented presented: UIViewController, presenting: UIViewController, source: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        ZoomAnimator(direction: .open, target: target, reduceMotion: reduceMotion())
    }

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        let startDim = closeStartDim ?? ZoomAnimator.dimAlpha
        closeStartDim = nil
        return ZoomAnimator(direction: .close, target: target, startDim: startDim,
                            reduceMotion: reduceMotion()) { [weak self] completed in
            if completed { self?.onDismissed?() }
        }
    }
}

/// Presents and dismisses one detail controller with the zoom transition. Owned by the view that
/// offers the detail; holds the presented controller and its driver while it is up.
@MainActor
final class ZoomPresentation {
    private(set) var presented: UIViewController?
    private var driver: ZoomTransitionDriver?
    private var gesture: ZoomDismissGesture?
    private(set) var isDismissing = false
    /// Called after the detail is gone, however the dismissal started.
    var onDismissed: (() -> Void)?
    /// Read at each open and close; a test can force the crossfade.
    var reduceMotion: () -> Bool = { UIAccessibility.isReduceMotionEnabled }

    var isPresenting: Bool { presented != nil }

    /// Presents `detail` from `presenter`, zooming out of `target`'s cell. Returns `false`, and
    /// does nothing, while `presenter` is off-window or already presenting something.
    @discardableResult
    func present(_ detail: UIViewController, from presenter: UIViewController, target: ZoomTarget) -> Bool {
        guard presented == nil, presenter.view.window != nil, presenter.presentedViewController == nil
        else { return false }
        let driver = ZoomTransitionDriver(target: target, reduceMotion: reduceMotion)
        driver.onDismissed = { [weak self] in self?.didDismiss() }
        detail.modalPresentationStyle = .custom
        detail.transitioningDelegate = driver
        self.driver = driver
        presented = detail
        presenter.present(detail, animated: true)
        gesture = ZoomDismissGesture(
            view: detail.view,
            canBegin: { [weak self, weak detail] in
                guard let self, let detail else { return false }
                return !self.isDismissing && !detail.isBeingPresented
            },
            onClose: { [weak self] dim in self?.dismiss(startDim: dim) })
        gesture?.onBegin = target.prepareClose
        return true
    }

    /// Closes the detail into its cell, starting the feed dim at `startDim` (a drag's current
    /// dim). No-op when nothing is presented or a close is running.
    func dismiss(startDim: CGFloat? = nil) {
        guard let presented, !isDismissing else { return }
        isDismissing = true
        driver?.closeStartDim = startDim
        presented.dismiss(animated: true)
    }

    private func didDismiss() {
        presented = nil
        driver = nil
        gesture = nil
        isDismissing = false
        onDismissed?()
    }
}
#endif
