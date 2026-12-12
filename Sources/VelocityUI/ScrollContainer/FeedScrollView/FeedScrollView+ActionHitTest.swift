// FeedScrollView+ActionHitTest.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

/// One resolved tap-target: the tagged node's action id and its rect in content coordinates.
struct TappedActionHit {
    let actionID: ActionID
    let rect: CGRect
}

/// A long-press target: the text node's index in its item's table, its descriptor, and its rect
/// in content coordinates.
struct TextNodeHit {
    let nodeIndex: Int
    let descriptor: TextDescriptor
    let rect: CGRect
    /// Where the text bitmap is drawn (inside bubble padding), in content coordinates.
    let drawRect: CGRect
    /// The width the text wraps at, the same one its raster used.
    let wrapWidth: CGFloat
}

extension FeedScrollView {

    /// Resolves a tap to the deepest action-tagged node under `contentPoint`, or `nil` if the tap
    /// only lands on untagged space. Walks the `ResolvedLayout` tree, not the fragment list — a
    /// tagged container synthesizes no `Fragment` of its own (see `Fragment.swift`), so fragments
    /// alone miss taps in a container's padding/gaps. Taps are rare, so no scroll-path bookkeeping.
    func resolveTappedAction(at contentPoint: CGPoint, in index: Int) -> TappedActionHit? {
        deepestNode(at: contentPoint, in: index) { table, nodeIndex in
            table.actionID(at: nodeIndex)
        }.map { TappedActionHit(actionID: $0.value, rect: $0.rect) }
    }

    /// Resolves a long-press to the deepest `.text` node under `contentPoint`. A selection
    /// is dropped by `revalidateTextSelection` as soon as its layout hash changes.
    func resolveTextNode(at contentPoint: CGPoint, in index: Int) -> TextNodeHit? {
        deepestNode(at: contentPoint, in: index) { (table, nodeIndex) -> (Int, TextDescriptor)? in
            guard case .text(let descriptor) = table.nodes[nodeIndex] else { return nil }
            return (nodeIndex, descriptor)
        }.map { hit in
            let column = currentLayout(at: index)?.textColumnWidth(ofNode: hit.value.0)
                ?? measureWidth(for: containerWidth, at: index)
            return TextNodeHit(
                nodeIndex: hit.value.0, descriptor: hit.value.1, rect: hit.rect, drawRect: hit.drawRect,
                wrapWidth: textWrapWidth(hit.value.1, columnWidth: column))
        }
    }

    /// Shared tree walk: the deepest node whose `match` is non-nil and whose frame contains the
    /// point wins. One walk for every resolver, so they cannot drift on coordinate math.
    private func deepestNode<T>(
        at contentPoint: CGPoint, in index: Int, match: (NodeTable, Int) -> T?
    ) -> (value: T, rect: CGRect, drawRect: CGRect)? {
        guard index < tables.count, let cellFrame = frameMap[index],
              let layout = currentLayout(at: index) else { return nil }
        return NodeHitTest.deepest(
            in: layout, table: tables[index], origin: cellFrame.origin, at: contentPoint, match: match)
    }
}
#endif
