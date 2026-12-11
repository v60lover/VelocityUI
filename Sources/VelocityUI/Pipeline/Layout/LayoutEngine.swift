// LayoutEngine.swift

#if canImport(UIKit)
import Foundation
import CoreGraphics

/// nonisolated async — runs on the cooperative pool, never touches @MainActor. Recursively
/// measures a NodeTable tree, parallelising children via TaskGroup, then applies `.frame()`
/// framing on top of `measureContent`'s intrinsic result.
public func measureNode(
    _ table: NodeTable,
    nodeIndex: Int,
    width: CGFloat,
    textPool: TextMeasurementPool
) async -> ResolvedLayout {
    guard nodeIndex >= 0, nodeIndex < table.nodes.count else {
        return .placeholder
    }
    let spec = table.frame(at: nodeIndex)
    let padding = table.padding(at: nodeIndex)
    // A fixed width in the spec overrides the incoming width proposal — the node (and,
    // for containers, everything measured beneath it) is measured at the framed width
    // rather than whatever width the parent proposed. Unspecified stays a pure passthrough.
    guard !padding.isZero else {
        let content = await measureContent(table, nodeIndex: nodeIndex, width: spec.width ?? width, textPool: textPool)
        return spec.isSpecified ? applyFrame(spec, to: content, table: table, nodeIndex: nodeIndex) : content
    }
    // Nesting, inside out: content, inner padding, the `.frame()` slot, outer padding.
    let slotWidth = spec.width ?? max(0, width - padding.outer.horizontal)
    let contentWidth = max(0, slotWidth - padding.inner.horizontal)
    var layout = await measureContent(table, nodeIndex: nodeIndex, width: contentWidth, textPool: textPool)
        .padded(by: padding.inner)
    if spec.isSpecified {
        layout = applyFrame(spec, to: layout, table: table, nodeIndex: nodeIndex, inner: padding.inner)
    }
    return layout.padded(by: padding.outer)
}

/// Per-`NodeKind` switch measuring each node's intrinsic size, oblivious to any
/// `.frame()` wrapping it — framing is applied by the caller (`measureNode`) after this
/// returns.
private func measureContent(
    _ table: NodeTable,
    nodeIndex: Int,
    width: CGFloat,
    textPool: TextMeasurementPool
) async -> ResolvedLayout {
    switch table.nodes[nodeIndex] {
    case .vstack(let d):
        return await measureVStack(
            table: table, nodeIndex: nodeIndex,
            width: width, textPool: textPool,
            spacing: d.spacing
        )
    case .hstack(let d):
        return await measureHStack(
            table: table, nodeIndex: nodeIndex,
            width: width, textPool: textPool,
            spacing: d.spacing, alignment: VVerticalAlignment(rawValue: d.alignment) ?? .center
        )
    case .decorated(let d):
        return await measureDecorated(table: table, nodeIndex: nodeIndex, descriptor: d, width: width, textPool: textPool)
    case .flow(let d):
        return await measureFlow(table: table, nodeIndex: nodeIndex, descriptor: d, width: width, textPool: textPool)

    case .zstack:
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
        return ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: maxW, height: maxH), children: children, nodeIndex: nodeIndex)

    case .text(let d):
        return await textPool.withContext { ctx in
            // A row measures at its own maxWidthFraction of the proposed column width -- the
            // user bubble (fraction ~0.8) wraps narrower than the assistant's full-width text
            // (fraction 1.0), same width-in/size-out contract as the grid's per-column
            // measurement (GridTextMeasurementTests).
            let availableWidth = width * CGFloat(d.maxWidthFraction)
            // backgroundChrome.padding insets the text within its bubble -- subtract it from the
            // measure width so wrapping respects the inset, matching the outer/inner frame split
            // applied below. `.zero` (no chrome, or roundedBackground's default) keeps this a
            // no-op, so unchromed rows measure exactly as before.
            let padding = d.backgroundChrome?.padding ?? .zero
            let measureWidth = max(0, availableWidth - padding.leading - padding.trailing)
            let size = ctx.measure(d, width: measureWidth)
            // A rule must span the full proposed width, not the near-zero intrinsic width of its
            // single-space content. This overrides maxWidthFraction intentionally: a rule always
            // spans the row.
            let resolvedTextWidth = d.ruleColor != nil ? availableWidth : size.width
            let outerWidth = resolvedTextWidth + padding.leading + padding.trailing
            let outerHeight = size.height + padding.top + padding.bottom
            // x is placed against the undivided column `width`, not `measureWidth`/`availableWidth`
            // -- a trailing row (bubble included) is flush with the column's right edge.
            let x: CGFloat
            switch d.alignment {
            case .leading: x = 0
            case .center: x = (width - outerWidth) / 2
            case .trailing: x = width - outerWidth
            }
            let totalFrame = CGRect(x: x, y: 0, width: outerWidth, height: outerHeight)
            guard padding != .zero else {
                return ResolvedLayout(totalFrame: totalFrame, nodeIndex: nodeIndex)
            }
            // contentFrame lives in the same local coordinate frame as totalFrame (both get
            // shifted together by a parent stack's `offsetBy`), so it must carry totalFrame's own
            // `x` offset (the alignment placement) in addition to the padding inset -- not just
            // the padding alone.
            let contentFrame = CGRect(x: x + padding.leading, y: padding.top, width: resolvedTextWidth, height: size.height)
            return ResolvedLayout(totalFrame: totalFrame, contentFrame: contentFrame, nodeIndex: nodeIndex)
        }

    case .image(let d):
        let h = d.aspectRatio.map { width / $0 } ?? width
        return ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: width, height: h), nodeIndex: nodeIndex)

    case .video(let d):
        let h = d.aspectRatio.map { width / $0 } ?? width
        return ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: width, height: h), nodeIndex: nodeIndex)

    case .gif(let d):
        let h = d.aspectRatio.map { width / $0 } ?? width
        return ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: width, height: h), nodeIndex: nodeIndex)

    case .spacer(let size):
        return ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: width, height: size), nodeIndex: nodeIndex)

    case .shelf(let d):
        return ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: width, height: d.height), nodeIndex: nodeIndex)

    case .hosting(let d):
        return ResolvedLayout(totalFrame: CGRect(origin: .zero, size: d.size), nodeIndex: nodeIndex)

    case .live(let d):
        return ResolvedLayout(totalFrame: CGRect(origin: .zero, size: d.size), nodeIndex: nodeIndex)

    case .icon(let d):
        return ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: d.size, height: d.size), nodeIndex: nodeIndex)

    case .customLayer:
        return ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: width, height: 44), nodeIndex: nodeIndex)
    }
}

// MARK: - Framing

/// Resolves a `.frame()` slot around `content`'s intrinsic measurement. A larger slot
/// positions content via `alignment` (padding/letterbox); a smaller slot wins and clamps
/// content via `min(intrinsic, framed)` — except a `.fill` image, which fills the slot
/// outright. Leaves report the aligned/clamped box as `contentFrame`; containers instead
/// shift every child by the same offset via `offsetBy`.
private func applyFrame(
    _ spec: FrameSpec,
    to content: ResolvedLayout,
    table: NodeTable,
    nodeIndex: Int,
    inner: VEdgeInsets = .zero
) -> ResolvedLayout {
    let intrinsic = content.totalFrame.size
    let framedW = spec.width ?? intrinsic.width
    let framedH = spec.height ?? intrinsic.height
    let slot = CGRect(x: 0, y: 0, width: framedW, height: framedH)

    let isFillImage: Bool = {
        if case .image(let d) = table.nodes[nodeIndex], d.contentMode == VContentMode.fill.rawValue {
            return true
        }
        return false
    }()

    let cw = isFillImage ? framedW : min(intrinsic.width, framedW)
    let ch = isFillImage ? framedH : min(intrinsic.height, framedH)
    let (ox, oy) = alignOffset(slot: slot.size, content: CGSize(width: cw, height: ch), alignment: spec.alignment)

    if content.children.isEmpty {
        // `inner` padding is part of the aligned box; the leaf draws inside it.
        let box = CGRect(x: ox, y: oy, width: cw, height: ch)
        let drawn = CGRect(
            x: box.minX + inner.leading, y: box.minY + inner.top,
            width: max(0, box.width - inner.horizontal), height: max(0, box.height - inner.vertical))
        return ResolvedLayout(
            totalFrame: slot,
            contentFrame: drawn,
            children: [],
            nodeIndex: nodeIndex
        )
    }

    return ResolvedLayout(
        totalFrame: slot,
        children: content.children.map { $0.offsetBy(dx: ox, dy: oy) },
        nodeIndex: nodeIndex
    )
}

/// (x, y) offset of an aligned content box within a slot, per `VAlignment`'s nine
/// SwiftUI-style positions. An exact-match content/slot is a no-op (0, 0); content larger than the
/// slot gets a negative offset (an overlay bigger than its host overhangs it evenly when centred).
func alignOffset(slot: CGSize, content: CGSize, alignment: VAlignment) -> (CGFloat, CGFloat) {
    let dx = slot.width - content.width
    let dy = slot.height - content.height

    let x: CGFloat
    switch alignment {
    case .topLeading, .leading, .bottomLeading: x = 0
    case .top, .center, .bottom: x = dx / 2
    case .topTrailing, .trailing, .bottomTrailing: x = dx
    }

    let y: CGFloat
    switch alignment {
    case .topLeading, .top, .topTrailing: y = 0
    case .leading, .center, .trailing: y = dy / 2
    case .bottomLeading, .bottom, .bottomTrailing: y = dy
    }

    return (x, y)
}

/// Synchronous, allocation-free intrinsic height for a single-image row — lets
/// `FeedScrollView.rebuildFrames` seed a real height before `measureNode` ever runs.
/// Returns `nil` for anything but a lone `.image` node. Must mirror `measureNode`'s
/// `.image` case exactly, including `.frame()` overrides, so the two never disagree.
func intrinsicHeight(for table: NodeTable, width: CGFloat) -> CGFloat? {
    guard table.nodes.count == 1, case .image(let d) = table.nodes[0] else { return nil }
    let spec = table.frame(at: 0)
    let padding = table.padding(at: 0)
    let slotWidth = spec.width ?? max(0, width - padding.outer.horizontal)
    let effectiveWidth = max(0, slotWidth - padding.inner.horizontal)
    let h = d.aspectRatio.map { effectiveWidth / $0 } ?? effectiveWidth
    return (spec.height ?? h + padding.inner.vertical) + padding.outer.vertical
}

// MARK: - Private helpers

/// Parallel measurement is unconditionally correct for VStack: each child independently
/// fills the full available width — siblings are irrelevant, now and after any future
/// node types are added. No sequential pass is ever needed here.
private func measureVStack(
    table: NodeTable, nodeIndex: Int,
    width: CGFloat, textPool: TextMeasurementPool,
    spacing: CGFloat
) async -> ResolvedLayout {
    let childIndices = table.children(of: nodeIndex)
    guard !childIndices.isEmpty else {
        return ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: width, height: 0), nodeIndex: nodeIndex)
    }

    var ordered = [(Int, ResolvedLayout)]()
    await withTaskGroup(of: (Int, ResolvedLayout).self) { group in
        for (i, ci) in childIndices.enumerated() {
            group.addTask {
                let r = await measureNode(table, nodeIndex: ci, width: width, textPool: textPool)
                return (i, r)
            }
        }
        for await pair in group { ordered.append(pair) }
    }
    ordered.sort { $0.0 < $1.0 }

    var cursor: CGFloat = 0
    var children: [ResolvedLayout] = []
    var crossMax: CGFloat = 0

    for (idx, (_, layout)) in ordered.enumerated() {
        children.append(layout.offsetBy(dy: cursor))
        cursor += layout.totalFrame.height
        if idx < ordered.count - 1 { cursor += spacing }
        crossMax = max(crossMax, layout.totalFrame.width)
    }

    let frame = CGRect(x: 0, y: 0, width: width, height: cursor)
    return ResolvedLayout(totalFrame: frame, children: children, nodeIndex: nodeIndex)
}

/// Two-pass HStack measurement: a serial pass measures fixed-size children in order (each
/// fed the width remaining after predecessors' claims), then a parallel pass splits leftover
/// width evenly across flexible (unframed `.text`) children. `.spacer` is measured inline
/// here, not via `measureNode`, because the shared `.spacer` case assumes the along-axis is
/// height — correct for VStack, wrong for HStack.
///
/// Spacers then share what is still free, so a row with a spacer fills `width`; a row without
/// one hugs its children. Children are placed on the cross axis by `alignment`.
private func measureHStack(
    table: NodeTable, nodeIndex: Int,
    width: CGFloat, textPool: TextMeasurementPool,
    spacing: CGFloat, alignment: VVerticalAlignment
) async -> ResolvedLayout {
    let childIndices = table.children(of: nodeIndex)
    guard !childIndices.isEmpty else {
        return ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: width, height: 0), nodeIndex: nodeIndex)
    }

    let totalSpacing = spacing * CGFloat(max(0, childIndices.count - 1))
    var remainingWidth = max(0, width - totalSpacing)

    var results = [ResolvedLayout?](repeating: nil, count: childIndices.count)
    var flexibleSlots: [(slot: Int, childIndex: Int)] = []

    for (i, ci) in childIndices.enumerated() {
        if case .text = table.nodes[ci], table.frame(at: ci).width == nil {
            flexibleSlots.append((i, ci))
            continue
        }
        // A fixed-width-framed .text lands here alongside the other fixed kinds — the
        // measureNode call below (not the inline .spacer fast path) applies its frame's
        // width via the same `spec.width ?? width` override every other framed node uses.
        let layout: ResolvedLayout
        if case .spacer(let size) = table.nodes[ci], table.frame(at: ci).width == nil {
            layout = ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: size, height: 0), nodeIndex: ci)
        } else {
            layout = await measureNode(table, nodeIndex: ci, width: remainingWidth, textPool: textPool)
        }
        remainingWidth = max(0, remainingWidth - layout.totalFrame.width)
        results[i] = layout
    }

    if !flexibleSlots.isEmpty {
        let perFlexWidth = remainingWidth / CGFloat(flexibleSlots.count)
        await withTaskGroup(of: (Int, ResolvedLayout).self) { group in
            for (slot, ci) in flexibleSlots {
                group.addTask {
                    let r = await measureNode(table, nodeIndex: ci, width: perFlexWidth, textPool: textPool)
                    return (slot, r)
                }
            }
            for await (slot, r) in group { results[slot] = r }
        }
    }

    growSpacers(&results, table: table, childIndices: childIndices, freeWidth: width - totalSpacing)

    let crossMax = results.reduce(CGFloat(0)) { max($0, $1?.totalFrame.height ?? 0) }
    var cursor: CGFloat = 0
    var children: [ResolvedLayout] = []

    for (idx, layout) in results.enumerated() {
        guard let layout else { continue }
        let slack = crossMax - layout.totalFrame.height
        let dy: CGFloat
        switch alignment {
        case .center: dy = slack / 2
        case .bottom: dy = slack
        case .top, .firstTextBaseline, .lastTextBaseline: dy = 0
        }
        children.append(layout.offsetBy(dx: cursor, dy: dy))
        cursor += layout.totalFrame.width
        if idx < results.count - 1 { cursor += spacing }
    }

    let frame = CGRect(x: 0, y: 0, width: cursor, height: crossMax)
    return ResolvedLayout(totalFrame: frame, children: children, nodeIndex: nodeIndex)
}

/// Splits the width the children left free evenly across the row's spacers, each keeping at
/// least its `minLength`. No-op for a row without spacers or without free width.
private func growSpacers(
    _ results: inout [ResolvedLayout?], table: NodeTable, childIndices: ArraySlice<Int>, freeWidth: CGFloat
) {
    var spacerSlots: [Int] = []
    var used: CGFloat = 0
    for (slot, ci) in childIndices.enumerated() {
        // A spacer with a `.frame(width:)` keeps that width, like any other fixed child.
        if case .spacer = table.nodes[ci], table.frame(at: ci).width == nil {
            spacerSlots.append(slot)
        } else {
            used += results[slot]?.totalFrame.width ?? 0
        }
    }
    guard !spacerSlots.isEmpty else { return }
    let share = max(0, freeWidth - used) / CGFloat(spacerSlots.count)
    for slot in spacerSlots {
        guard let spacer = results[slot], share > spacer.totalFrame.width else { continue }
        results[slot] = ResolvedLayout(
            totalFrame: CGRect(x: 0, y: 0, width: share, height: 0), nodeIndex: spacer.nodeIndex)
    }
}
#endif
