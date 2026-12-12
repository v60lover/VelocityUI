// LayoutEngine+ZStack.swift

#if canImport(UIKit)
import CoreGraphics

/// Measures every child at the proposed width; the stack is as large as its largest child.
func measureZStack(
    table: NodeTable,
    nodeIndex: Int,
    descriptor: ZStackDescriptor,
    width: CGFloat,
    textPool: TextMeasurementPool
) async -> ResolvedLayout {
    let childIndices = table.children(of: nodeIndex)
    var maxW: CGFloat = 0
    var maxH: CGFloat = 0
    var children: [ResolvedLayout] = []
    await withTaskGroup(of: (Int, ResolvedLayout).self) { group in
        for (i, ci) in childIndices.enumerated() {
            group.addTask {
                let r = await measureNode(table, nodeIndex: ci, width: width, textPool: textPool)
                return (i, r)
            }
        }
        var results = [(Int, ResolvedLayout)]()
        for await pair in group { results.append(pair) }
        results.sort { $0.0 < $1.0 }
        for (_, r) in results {
            maxW = max(maxW, r.totalFrame.width)
            maxH = max(maxH, r.totalFrame.height)
            children.append(r)
        }
    }
    // Each child is placed inside the stack's box (the largest child), like SwiftUI's ZStack.
    let alignment = VAlignment(rawValue: descriptor.alignment) ?? .center
    let slot = CGSize(width: maxW, height: maxH)
    children = children.map { child in
        let (dx, dy) = alignOffset(slot: slot, content: child.totalFrame.size, alignment: alignment)
        return child.offsetBy(dx: dx, dy: dy)
    }
    return ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: maxW, height: maxH), children: children, nodeIndex: nodeIndex)
}
#endif
