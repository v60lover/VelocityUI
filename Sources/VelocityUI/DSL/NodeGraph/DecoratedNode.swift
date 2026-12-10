// DecoratedNode.swift

import Foundation
import CoreGraphics

// MARK: - DecorationDescriptor

/// Flat-table row for `.background(_:cornerRadius:)` and `.overlay(alignment:_:)`: a container whose
/// first child is the content (it decides the size) and whose optional second child is the overlay.
public struct DecorationDescriptor: Sendable {
    /// Painted behind the content, at the row's full frame.
    public let background: RoundedBackgroundDescriptor?
    /// Set when the row's second child is an overlay; places it inside the content's box.
    public let overlayAlignment: VAlignment?
    public let layoutHash: Int
    public let appearanceHash: Int

    public init(
        background: RoundedBackgroundDescriptor?, overlayAlignment: VAlignment?,
        layoutHash: Int, appearanceHash: Int
    ) {
        self.background = background
        self.overlayAlignment = overlayAlignment
        self.layoutHash = layoutHash
        self.appearanceHash = appearanceHash
    }
}

// MARK: - DecoratedNode

/// Layer-1 node behind `.background` and `.overlay`. A node rather than a folded spec so modifier
/// order works like SwiftUI: `.padding()` outside it pads the painted box, inside it pads the content.
public struct DecoratedNode: RenderNode {
    /// Layer-1-internal, consumed by `flatten()`.
    public let content: any RenderNode
    public let overlay: (any RenderNode)?
    public let background: RoundedBackgroundDescriptor?
    public let overlayAlignment: VAlignment

    /// Overlay placement is geometry; the background is paint only.
    public var layoutHash: Int {
        var h = Hasher()
        h.combine("decorated")
        h.combine(content.layoutHash)
        if let overlay {
            h.combine(overlayAlignment)
            h.combine(overlay.layoutHash)
        }
        return h.finalize()
    }

    public var appearanceHash: Int {
        var h = Hasher()
        h.combine(content.appearanceHash)
        h.combine(overlay?.appearanceHash)
        h.combine(background?.color)
        h.combine(background?.cornerRadius)
        return h.finalize()
    }
}

extension RenderNode {
    /// Paints a rounded colour behind this node, sized to it. Rounded at raster time (never
    /// `CALayer.cornerRadius`). Put `.padding()` before it to grow the painted box.
    public func background(_ color: VColorDescriptor, cornerRadius: CGFloat = 0) -> DecoratedNode {
        DecoratedNode(
            content: self, overlay: nil,
            background: RoundedBackgroundDescriptor(cornerRadius: max(0, cornerRadius), color: color),
            overlayAlignment: .center)
    }

    /// Draws `overlay` on top of this node, placed by `alignment` inside this node's box (e.g. a
    /// "LIVE" badge at `.topTrailing` over a video). The overlay never changes this node's size.
    public func overlay(alignment: VAlignment = .center, _ overlay: () -> any RenderNode) -> DecoratedNode {
        DecoratedNode(content: self, overlay: overlay(), background: nil, overlayAlignment: alignment)
    }
}
