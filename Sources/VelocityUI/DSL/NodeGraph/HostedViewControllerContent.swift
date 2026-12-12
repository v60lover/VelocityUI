// HostedViewControllerContent.swift

#if canImport(UIKit)
import UIKit
import SwiftUI
import os

/// Like `HostedViewContent`, for content that needs a view controller: navigation pushes, sheets,
/// appearance callbacks. The controller becomes a child of the feed's nearest view controller
/// while its view is on screen.
public protocol HostedViewControllerContent: Sendable, Hashable {
    @MainActor func makeViewController() -> UIViewController
    /// Applies this value to a live controller built from another value. Return false to rebuild.
    @MainActor func update(_ controller: UIViewController) -> Bool
    /// Same meaning as `HostedViewContent.reuseID`.
    var reuseID: String? { get }
    @MainActor func reset(_ controller: UIViewController)
}

extension HostedViewControllerContent {
    @MainActor public func update(_ controller: UIViewController) -> Bool { false }
    public var reuseID: String? { nil }
    @MainActor public func reset(_ controller: UIViewController) {}
}

/// Hosts a SwiftUI view value; a new value replaces `rootView` instead of rebuilding.
struct SwiftUIHostedContent<V: View & Sendable & Hashable>: HostedViewControllerContent {
    let view: V

    @MainActor func makeViewController() -> UIViewController {
        let host = UIHostingController(rootView: view)
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        return host
    }

    @MainActor func update(_ controller: UIViewController) -> Bool {
        guard let host = controller as? UIHostingController<V> else { return false }
        host.rootView = view
        return true
    }
}

/// The view the store and coordinator see for controller content. It adds its controller as a
/// child of the nearest view controller when it enters a view tree, and removes it when it leaves.
final class HostedControllerView: UIView {
    let controller: UIViewController
    private weak var containedIn: UIViewController?

    init(controller: UIViewController) {
        self.controller = controller
        super.init(frame: .zero)
        controller.view.frame = bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(controller.view)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("use init(controller:)") }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        if superview == nil {
            leaveParent()
        } else if containedIn == nil {
            joinParent()
        }
    }

    private func joinParent() {
        var responder: UIResponder? = superview
        while let r = responder, !(r is UIViewController) { responder = r.next }
        guard let parent = responder as? UIViewController else {
            #if DEBUG
            Logger(subsystem: "VelocityUI", category: "hosting").warning(
                "HostingNode controller content has no parent view controller; showing its view only")
            #endif
            return
        }
        parent.addChild(controller)
        controller.didMove(toParent: parent)
        containedIn = parent
    }

    private func leaveParent() {
        guard containedIn != nil else { return }
        controller.willMove(toParent: nil)
        controller.removeFromParent()
        containedIn = nil
    }
}
#endif
