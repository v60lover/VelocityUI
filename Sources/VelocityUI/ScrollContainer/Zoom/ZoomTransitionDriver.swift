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

    init(target: ZoomTarget) {
        self.target = target
    }

    func animationController(
        forPresented presented: UIViewController, presenting: UIViewController, source: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        ZoomAnimator(direction: .open, target: target)
    }

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        ZoomAnimator(direction: .close, target: target) { [weak self] completed in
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
    private var isDismissing = false
    /// Called after the detail is gone, however the dismissal started.
    var onDismissed: (() -> Void)?

    var isPresenting: Bool { presented != nil }

    /// Presents `detail` from `presenter`, zooming out of `target`'s cell. Returns `false`, and
    /// does nothing, while `presenter` is off-window or already presenting something.
    @discardableResult
    func present(_ detail: UIViewController, from presenter: UIViewController, target: ZoomTarget) -> Bool {
        guard presented == nil, presenter.view.window != nil, presenter.presentedViewController == nil
        else { return false }
        let driver = ZoomTransitionDriver(target: target)
        driver.onDismissed = { [weak self] in self?.didDismiss() }
        detail.modalPresentationStyle = .custom
        detail.transitioningDelegate = driver
        self.driver = driver
        presented = detail
        presenter.present(detail, animated: true)
        return true
    }

    /// Closes the detail into its cell. No-op when nothing is presented or a close is running.
    func dismiss() {
        guard let presented, !isDismissing else { return }
        isDismissing = true
        presented.dismiss(animated: true)
    }

    private func didDismiss() {
        presented = nil
        driver = nil
        isDismissing = false
        onDismissed?()
    }
}
#endif
