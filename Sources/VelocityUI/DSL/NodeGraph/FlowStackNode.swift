// FlowStackNode.swift

import Foundation
import CoreGraphics

// MARK: - FlowStackDescriptor

/// Flat-table row for `FlowStackNode`: a container that lays its children out left to right and
/// wraps to a new line when the next child does not fit.
public struct FlowStackDescriptor: Sendable {
    /// Places each line inside the container's width.
    public let alignment: VHorizontalAlignment
    /// Gap between two children on the same line.
    public let spacing: CGFloat
    /// Gap between two lines.
    public let lineSpacing: CGFloat
    public let layoutHash: Int
    public let appearanceHash: Int

    public init(
        alignment: VHorizontalAlignment, spacing: CGFloat, lineSpacing: CGFloat,
        layoutHash: Int, appearanceHash: Int
    ) {
        self.alignment = alignment
        self.spacing = spacing
        self.lineSpacing = lineSpacing
        self.layoutHash = layoutHash
        self.appearanceHash = appearanceHash
    }
}

// MARK: - FlowStackNode

/// A wrapping row, e.g. a list of tags. Each child keeps its own width (measured against the
/// container width), lines are top-aligned, and the container takes the full proposed width.
public struct FlowStackNode: RenderNode {
    public let alignment: VHorizontalAlignment
    public let spacing: CGFloat
    public let lineSpacing: CGFloat
    /// Layer-1-internal. Consumed by flatten() at the Layer 1/2 boundary.
    public let children: [any RenderNode]

    public init(
        alignment: VHorizontalAlignment = .leading,
        spacing: CGFloat = 8,
        lineSpacing: CGFloat = 8,
        @RenderNodeBuilder _ content: () -> [any RenderNode]
    ) {
        self.alignment = alignment
        self.spacing = spacing
        self.lineSpacing = lineSpacing
        self.children = content()
    }

    public var layoutHash: Int {
        var h = Hasher()
        h.combine("flow")
        h.combine(alignment)
        h.combine(spacing)
        h.combine(lineSpacing)
        for child in children { h.combine(child.layoutHash) }
        return h.finalize()
    }

    public var appearanceHash: Int {
        var h = Hasher()
        for child in children { h.combine(child.appearanceHash) }
        return h.finalize()
    }
}
