// HostingNode.swift

import CoreGraphics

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

    var hashable: AnyHashable {
        switch self {
        case .view(let c): AnyHashable(c)
        }
    }

    @MainActor func makeView() -> UIView {
        switch self {
        case .view(let c): c.makeView()
        }
    }

    @MainActor func update(_ view: UIView) -> Bool {
        switch self {
        case .view(let c): c.update(view)
        }
    }

    var reuseID: String? {
        switch self {
        case .view(let c): c.reuseID
        }
    }

    @MainActor func reset(_ view: UIView) {
        switch self {
        case .view(let c): c.reset(view)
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
        return h.finalize()
    }

    var descriptor: HostingDescriptor {
        HostingDescriptor(content: content, hostedSize: size, layoutHash: layoutHash, appearanceHash: appearanceHash)
    }
}
#endif
