// HostingNode.swift

import CoreGraphics

/// Who gets a one-finger vertical drag that starts on a hosted view.
public enum HostedVerticalScroll: Sendable, Hashable {
    /// The feed scrolls; the view keeps taps, pinches, horizontal and two-finger drags.
    case feed
    /// The view's own scroll view takes the drag while it can scroll that way; at its edge the
    /// feed takes it. Ignored for a slot taller than the feed.
    case inner
}

/// Declared slot size of a `HostingNode`. The view is never measured.
public enum HostedSize: Sendable, Hashable {
    case fixed(CGSize)
    /// The width the parent proposes, at a fixed height.
    case fillWidth(height: CGFloat)

    func resolved(proposedWidth: CGFloat) -> CGSize {
        switch self {
        case .fixed(let size): size
        case .fillWidth(let height): CGSize(width: max(0, proposedWidth), height: max(0, height))
        }
    }
}

#if !canImport(UIKit)
/// Hosted views need UIKit; elsewhere a hosting slot is geometry only.
enum HostedContentBox: Sendable {}
#else
import UIKit
import SwiftUI

/// A developer's live `UIView`, described by value so it can travel through the layout pipeline.
/// Equal values must describe the same view state.
public protocol HostedViewContent: Sendable, Hashable {
    /// Builds the view. Main thread, once per mount; never during layout.
    @MainActor func makeView() -> UIView
    /// Applies this value to a live view built from another value. Return false to rebuild instead.
    @MainActor func update(_ view: UIView) -> Bool
    /// Views with the same id may be handed to another post after `reset(_:)` and `update(_:)`.
    /// nil (the default) keeps every view with its own post.
    var reuseID: String? { get }
    /// Clears a view's state before another post reuses it.
    @MainActor func reset(_ view: UIView)
}

extension HostedViewContent {
    @MainActor public func update(_ view: UIView) -> Bool { false }
    public var reuseID: String? { nil }
    @MainActor public func reset(_ view: UIView) {}
}

/// What a hosting slot builds. Compared by value, so a changed value reaches the live view.
enum HostedContentBox: Sendable {
    case view(any HostedViewContent)
    case controller(any HostedViewControllerContent)

    var hashable: AnyHashable {
        switch self {
        case .view(let c): AnyHashable(c)
        case .controller(let c): AnyHashable(c)
        }
    }

    /// A controller is wrapped in a `HostedControllerView`, which handles containment itself.
    @MainActor func makeView() -> UIView {
        switch self {
        case .view(let c): c.makeView()
        case .controller(let c): HostedControllerView(controller: c.makeViewController())
        }
    }

    @MainActor func update(_ view: UIView) -> Bool {
        switch self {
        case .view(let c): return c.update(view)
        case .controller(let c):
            guard let host = view as? HostedControllerView else { return false }
            return c.update(host.controller)
        }
    }

    var reuseID: String? {
        switch self {
        case .view(let c): c.reuseID
        case .controller(let c): c.reuseID
        }
    }

    @MainActor func reset(_ view: UIView) {
        switch self {
        case .view(let c): c.reset(view)
        case .controller(let c): if let host = view as? HostedControllerView { c.reset(host.controller) }
        }
    }
}

/// A slot of declared size showing a developer's live `UIView`.
///
/// - The view is built on main only while its slot is on screen, and only a few exist at once;
///   other slots show a plain placeholder of the same size, so layout never jumps.
/// - A changed `content` value is applied with `update(_:)`; size changes re-layout the cell.
public struct HostingNode: RenderNode {
    let content: HostedContentBox
    public let size: HostedSize
    public private(set) var verticalScroll: HostedVerticalScroll = .feed

    /// Sets who gets vertical drags that start on this view. Default `.feed`.
    public func verticalScroll(_ policy: HostedVerticalScroll) -> HostingNode {
        var copy = self
        copy.verticalScroll = policy
        return copy
    }

    public init<Content: HostedViewControllerContent>(_ content: Content, size: CGSize) {
        self.content = .controller(content)
        self.size = .fixed(size)
    }

    public init<Content: HostedViewControllerContent>(_ content: Content, height: CGFloat) {
        self.content = .controller(content)
        self.size = .fillWidth(height: height)
    }

    /// A SwiftUI view, hosted in a child `UIHostingController`. Equal values must render the same.
    public init<V: View & Sendable & Hashable>(swiftUI view: V, size: CGSize) {
        self.init(SwiftUIHostedContent(view: view), size: size)
    }

    public init<V: View & Sendable & Hashable>(swiftUI view: V, height: CGFloat) {
        self.init(SwiftUIHostedContent(view: view), height: height)
    }

    public init<Content: HostedViewContent>(_ content: Content, size: CGSize) {
        self.content = .view(content)
        self.size = .fixed(size)
    }

    /// Fills the proposed width at a fixed height.
    public init<Content: HostedViewContent>(_ content: Content, height: CGFloat) {
        self.content = .view(content)
        self.size = .fillWidth(height: height)
    }

    public var layoutHash: Int {
        var h = Hasher()
        h.combine("hosting")
        h.combine(size)
        return h.finalize()
    }

    public var appearanceHash: Int {
        var h = Hasher()
        h.combine(content.hashable)
        h.combine(verticalScroll)
        return h.finalize()
    }

    var descriptor: HostingDescriptor {
        HostingDescriptor(content: content, hostedSize: size, verticalScroll: verticalScroll,
                          layoutHash: layoutHash, appearanceHash: appearanceHash)
    }
}
#endif
