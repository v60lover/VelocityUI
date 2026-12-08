// NodeHitTest.swift

#if canImport(UIKit)
import CoreGraphics

/// Pure layout-tree hit test shared by the feed and shelf cards.
enum NodeHitTest {
    /// The deepest node whose `match` is non-nil and whose frame contains `point`. `origin` is where
    /// the layout's root sits in `point`'s coordinate space; returned rects are in that space too.
    /// Walks the `ResolvedLayout` tree (not fragments) so a tagged container's padding still hits.
    static func deepest<T>(
        in layout: ResolvedLayout, table: NodeTable, origin: CGPoint, at point: CGPoint,
        match: (NodeTable, Int) -> T?
    ) -> (value: T, rect: CGRect, drawRect: CGRect)? {
        var best: (value: T, rect: CGRect, drawRect: CGRect, depth: Int)?

        // `totalFrame` is local to the parent, so each level's absolute origin is the next parentOrigin.
        func walk(_ node: ResolvedLayout, parentOrigin: CGPoint, depth: Int) {
            let absoluteFrame = node.totalFrame.offsetBy(dx: parentOrigin.x, dy: parentOrigin.y)
            if node.nodeIndex >= 0, let value = match(table, node.nodeIndex),
               absoluteFrame.contains(point), best == nil || depth > best!.depth {
                let drawFrame = (node.contentFrame ?? node.totalFrame)
                    .offsetBy(dx: parentOrigin.x, dy: parentOrigin.y)
                best = (value, absoluteFrame, drawFrame, depth)
            }
            for child in node.children {
                walk(child, parentOrigin: absoluteFrame.origin, depth: depth + 1)
            }
        }
        walk(layout, parentOrigin: origin, depth: 0)
        return best.map { ($0.value, $0.rect, $0.drawRect) }
    }
}
#endif
