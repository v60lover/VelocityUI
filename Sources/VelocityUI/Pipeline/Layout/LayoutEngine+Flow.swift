// LayoutEngine+Flow.swift

#if canImport(UIKit)
import CoreGraphics

/// Children are independent (each is proposed the full width), so they are measured in parallel;
/// line breaking is a serial pass afterwards. The row takes the full proposed width.
func measureFlow(
    table: NodeTable, nodeIndex: Int, descriptor: FlowStackDescriptor,
    width: CGFloat, textPool: TextMeasurementPool
) async -> ResolvedLayout {
    let childIndices = Array(table.children(of: nodeIndex))
    var measured = [ResolvedLayout?](repeating: nil, count: childIndices.count)
    await withTaskGroup(of: (Int, ResolvedLayout).self) { group in
        for (i, ci) in childIndices.enumerated() {
            group.addTask { (i, await measureNode(table, nodeIndex: ci, width: width, textPool: textPool)) }
        }
        for await (i, layout) in group { measured[i] = layout }
    }
    let sizes = measured.map { $0?.totalFrame.size ?? .zero }
    let origins = flowOrigins(sizes: sizes, width: width, descriptor: descriptor)
    var children: [ResolvedLayout] = []
    var height: CGFloat = 0
    for (i, layout) in measured.enumerated() {
        guard let layout else { continue }
        let f = layout.totalFrame
        children.append(layout.offsetBy(dx: origins[i].x - f.minX, dy: origins[i].y - f.minY))
        height = max(height, origins[i].y + f.height)
    }
    return ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: width, height: height), children: children, nodeIndex: nodeIndex)
}

/// Pure line-breaking: a child goes on the current line if it fits after `spacing`, otherwise it
/// opens a new line. The first child of a line takes no leading spacing.
func flowOrigins(sizes: [CGSize], width: CGFloat, descriptor: FlowStackDescriptor) -> [CGPoint] {
    var origins = [CGPoint](repeating: .zero, count: sizes.count)
    var lineStart = 0
    var x: CGFloat = 0
    var y: CGFloat = 0
    var lineHeight: CGFloat = 0

    func closeLine(end: Int) {
        guard lineStart < end else { return }
        let slack = max(0, width - x)
        let shift: CGFloat
        switch descriptor.alignment {
        case .leading: shift = 0
        case .center: shift = slack / 2
        case .trailing: shift = slack
        }
        for j in lineStart..<end { origins[j].x += shift }
    }

    for (i, size) in sizes.enumerated() {
        if i > lineStart, x + descriptor.spacing + size.width > width {
            closeLine(end: i)
            y += lineHeight + descriptor.lineSpacing
            lineStart = i
            x = 0
            lineHeight = 0
        }
        if i > lineStart { x += descriptor.spacing }
        origins[i] = CGPoint(x: x, y: y)
        x += size.width
        lineHeight = max(lineHeight, size.height)
    }
    closeLine(end: sizes.count)
    return origins
}
#endif
