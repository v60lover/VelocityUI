// LayoutEngine+Decorated.swift

#if canImport(UIKit)
import CoreGraphics

/// The row takes its content's frame. The content child is moved back to (0, 0) because
/// `collectFragments` adds the row's own origin to its children.
func measureDecorated(
    table: NodeTable, nodeIndex: Int, descriptor: DecorationDescriptor,
    width: CGFloat, textPool: TextMeasurementPool
) async -> ResolvedLayout {
    let childIndices = Array(table.children(of: nodeIndex))
    guard let contentIndex = childIndices.first else {
        return ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: width, height: 0), nodeIndex: nodeIndex)
    }
    let content = await measureNode(table, nodeIndex: contentIndex, width: width, textPool: textPool)
    let box = content.totalFrame
    var children = [content.offsetBy(dx: -box.minX, dy: -box.minY)]
    if let alignment = descriptor.overlayAlignment, childIndices.count > 1 {
        let overlay = await measureNode(table, nodeIndex: childIndices[1], width: box.width, textPool: textPool)
        let (dx, dy) = alignOffset(slot: box.size, content: overlay.totalFrame.size, alignment: alignment)
        children.append(overlay.offsetBy(dx: dx - overlay.totalFrame.minX, dy: dy - overlay.totalFrame.minY))
    }
    return ResolvedLayout(totalFrame: box, children: children, nodeIndex: nodeIndex)
}
#endif
