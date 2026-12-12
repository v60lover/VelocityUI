// ResolvedLayout.swift

import Foundation
import CoreGraphics

/// The output of measureNode for a single node.
/// Sendable value type — crosses actor boundaries freely.
public struct ResolvedLayout: Sendable {
    public let totalFrame: CGRect
    /// Leaf-only content box within `totalFrame`, set by `.frame()` framing when the slot
    /// is larger/smaller than intrinsic content. `nil` in the unframed case, and always
    /// nil for containers, which shift `children` instead.
    public let contentFrame: CGRect?
    public let children: [ResolvedLayout]
    /// Index of the corresponding node in NodeTable.nodes.
    /// -1 for manually constructed layouts (e.g. placeholder, test fixtures).
    public let nodeIndex: Int
    /// Text leaves only: the column width the text was measured in, so raster wraps the same lines.
    public let textColumnWidth: CGFloat?

    /// Creates a layout node with local child coordinates.
    public init(
        totalFrame: CGRect,
        contentFrame: CGRect? = nil,
        children: [ResolvedLayout] = [],
        nodeIndex: Int = -1,
        textColumnWidth: CGFloat? = nil
    ) {
        self.totalFrame = totalFrame
        self.contentFrame = contentFrame
        self.children = children
        self.nodeIndex = nodeIndex
        self.textColumnWidth = textColumnWidth
    }

    // Offsets totalFrame/contentFrame only — children stay in local coordinate space.
    // collectFragments reconstructs absolute positions from parentOrigin; shifting
    // children here too would double-count offsets at every nesting level.
    public func offsetBy(dy: CGFloat) -> ResolvedLayout {
        ResolvedLayout(
            totalFrame: totalFrame.offsetBy(dx: 0, dy: dy),
            contentFrame: contentFrame?.offsetBy(dx: 0, dy: dy),
            children: children,
            nodeIndex: nodeIndex,
            textColumnWidth: textColumnWidth
        )
    }

    public func offsetBy(dx: CGFloat, dy: CGFloat) -> ResolvedLayout {
        ResolvedLayout(
            totalFrame: totalFrame.offsetBy(dx: dx, dy: dy),
            contentFrame: contentFrame?.offsetBy(dx: dx, dy: dy),
            children: children,
            nodeIndex: nodeIndex,
            textColumnWidth: textColumnWidth
        )
    }

    public static let placeholder = ResolvedLayout(totalFrame: .zero)

    /// The measured column of text node `node` anywhere in this tree, if it was laid out.
    func textColumnWidth(ofNode node: Int) -> CGFloat? {
        if nodeIndex == node { return textColumnWidth }
        for child in children { if let w = child.textColumnWidth(ofNode: node) { return w } }
        return nil
    }

    /// Grows `totalFrame` by `insets` (keeping its origin) and moves the content in by
    /// (leading, top): a leaf's draw box via `contentFrame`, a container's `children`.
    func padded(by insets: VEdgeInsets) -> ResolvedLayout {
        guard insets != .zero else { return self }
        let total = CGRect(
            x: totalFrame.minX, y: totalFrame.minY,
            width: totalFrame.width + insets.horizontal, height: totalFrame.height + insets.vertical)
        if children.isEmpty {
            let content = (contentFrame ?? totalFrame).offsetBy(dx: insets.leading, dy: insets.top)
            return ResolvedLayout(totalFrame: total, contentFrame: content, nodeIndex: nodeIndex, textColumnWidth: textColumnWidth)
        }
        return ResolvedLayout(
            totalFrame: total,
            children: children.map { $0.offsetBy(dx: insets.leading, dy: insets.top) },
            nodeIndex: nodeIndex)
    }
}
