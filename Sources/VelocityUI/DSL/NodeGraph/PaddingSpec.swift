// PaddingSpec.swift

import Foundation
import CoreGraphics

// MARK: - PaddingSpec

/// Insets recorded for one node by `.padding(_:)`, split by where they sit relative to the node's
/// `.frame()` slot: `inner` paddings are inside the slot, `outer` ones around it.
public struct PaddingSpec: Hashable, Sendable {
    public var inner: VEdgeInsets
    public var outer: VEdgeInsets

    public init(inner: VEdgeInsets = .zero, outer: VEdgeInsets = .zero) {
        self.inner = inner
        self.outer = outer
    }

    public static let zero = PaddingSpec()

    public var isZero: Bool { inner == .zero && outer == .zero }
}

extension VEdgeInsets {
    var horizontal: CGFloat { leading + trailing }
    var vertical: CGFloat { top + bottom }

    static func + (a: VEdgeInsets, b: VEdgeInsets) -> VEdgeInsets {
        VEdgeInsets(top: a.top + b.top, leading: a.leading + b.leading,
                    bottom: a.bottom + b.bottom, trailing: a.trailing + b.trailing)
    }
}

extension NodeTable {
    /// The `.padding()` insets recorded for `i`, or `.zero` when nothing in the table is padded.
    public func padding(at i: Int) -> PaddingSpec {
        guard let paddings, i >= 0, i < paddings.count else { return .zero }
        return paddings[i]
    }
}

// MARK: - PaddingModifierNode

/// Transparent Layer-1-only wrapper produced by `.padding(_:)`. Like `FrameModifierNode` it is not
/// a `NodeKind` case: `flatten()` folds it into `NodeTable.paddings` at the wrapped node's index.
public struct PaddingModifierNode: RenderNode {
    public let content: any RenderNode
    public let insets: VEdgeInsets

    /// Padding is geometry: a change must miss `CacheKey` and re-measure.
    public var layoutHash: Int {
        var h = Hasher()
        h.combine("padding")
        h.combine(insets)
        h.combine(content.layoutHash)
        return h.finalize()
    }

    public var appearanceHash: Int { content.appearanceHash }
}

extension RenderNode {
    /// Adds space around this node, like SwiftUI's `.padding(_:)`. Order matters the same way:
    /// `.padding(8).frame(height: 100)` puts the padding inside the 100pt slot,
    /// `.frame(height: 100).padding(8)` puts it around the slot. Paddings at the same level add up.
    ///
    /// - Important: erases the node to `PaddingModifierNode`, so apply type-specific modifiers first.
    public func padding(_ insets: VEdgeInsets) -> PaddingModifierNode {
        PaddingModifierNode(content: self, insets: insets)
    }

    /// The same padding on all four edges.
    public func padding(_ all: CGFloat) -> PaddingModifierNode {
        PaddingModifierNode(content: self, insets: VEdgeInsets(all: all))
    }
}
