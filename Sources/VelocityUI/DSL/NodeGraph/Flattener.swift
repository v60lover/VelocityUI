// Flattener.swift

import Foundation
import CoreGraphics

/// Converts a Layer 1 DSL tree into a flat, existential-free NodeTable at the Layer 1/2 boundary.
/// Only this call touches Layer-1-internal DSL children arrays; after it, zero `any RenderNode`
/// references exist in or past the returned table.
///
/// All existential type tests live in the single `switch` inside `visit` — a new DSL node type
/// only needs a case there. Modifier nodes (padding etc.) should fold into their target
/// descriptor's layout contribution at measure time, not become NodeKind cases.
///
/// - Parameter contentSizeCategory: Dynamic Type category baked into every `TextDescriptor`.
///   `flatten()` is the only `@MainActor` boundary aware of the live trait environment, so it's
///   where this enters the pipeline. Folds into `NodeTable.layoutHash` only when the tree contains
///   a text node — see `sawText` below for why unconditional folding would be wrong.
@MainActor
public func flatten<ID: Hashable & Sendable>(
    _ root: any RenderNode,
    itemID: ID,
    contentSizeCategory: VContentSizeCategory = .unspecified
) -> NodeTable {
    var nodes: [NodeKind] = []
    var parentIndices: [Int] = []
    // Sparse — only `.frame()`-wrapped indices get an entry. Empty in the common unframed case so
    // the final `frames` array collapses to `nil` and NodeTable never allocates for unframed cells.
    var frameByIndex: [Int: FrameSpec] = [:]
    var blockIDByIndex: [Int: BlockID] = [:]
    var actionIDByIndex: [Int: ActionID] = [:]
    var paddingByIndex: [Int: PaddingSpec] = [:]
    var animationByIndex: [Int: NodeAnimationBinding] = [:]
    // Set the first time a TextNode is visited. Gates whether contentSizeCategory folds into the
    // top-level layoutHash — unconditional folding would misclassify category-blind, pure-image
    // trees as `.media` instead of `.none` on every Dynamic Type change.
    var sawText = false

    func visit(_ node: any RenderNode, parent: Int) {
        // Unwrap the FrameModifierNode chain (transparent — contributes no NodeKind/parentIndices entry
        // of its own; the wrapped node lands at `myIndex` as if `.frame()` never wrapped it).
        //
        // Traversal hits the OUTERMOST `.frame()` first, so the newly-unwrapped frame is `inner` (closer
        // to content) and the accumulated `spec` is `outer` in the merge call below — do not swap these,
        // or the outer frame wins instead of the inner one per the merge contract.
        var node = node
        var spec = FrameSpec.unspecified
        var blockID: BlockID?
        var actionID: ActionID?
        var animation: NodeAnimationBinding?
        // A padding met before any `.frame()` wraps the slot (outer); one met after sits inside it.
        var padding = PaddingSpec.zero
        var sawFrame = false
        while true {
            if let f = node as? FrameModifierNode {
                spec = FrameSpec.merge(inner: f.spec, outer: spec)
                sawFrame = true
                node = f.content
            } else if let p = node as? PaddingModifierNode {
                if sawFrame { padding.inner = padding.inner + p.insets } else { padding.outer = padding.outer + p.insets }
                node = p.content
            } else if let modifier = node as? RenderIDModifierNode {
                blockID = blockID ?? modifier.blockID
                node = modifier.content
            } else if let modifier = node as? ActionModifierNode {
                actionID = actionID ?? modifier.actionID
                node = modifier.content
            } else if let modifier = node as? AnimationModifierNode {
                animation = animation ?? modifier.binding
                node = modifier.content
            } else {
                break
            }
        }

        if let shelf = node as? ShelfNode {
            assert(!spec.isSpecified && actionID == nil && animation == nil && padding.isZero,
                "ShelfNode does not support .frame()/.padding()/.action()/.animation() — size it with .shelfHeight()/.cardWidth()")
            let myIndex = nodes.count
            // Same ordinal `NodeTable.leafOrdinals()` assigns this node later: leaves before it.
            let ordinal = nodes.reduce(0) { count, kind in
                switch kind {
                case .vstack, .hstack, .zstack, .decorated, .flow: count
                default: count + 1
                }
            }
            let key = canonicalBlockKey(itemID: itemID, blockID: blockID, logicalOrdinal: ordinal)
            parentIndices.append(parent)
            nodes.append(.shelf(shelf.makeDescriptor(shelfKey: key, contentSizeCategory: contentSizeCategory)))
            if let blockID { blockIDByIndex[myIndex] = blockID }
            return
        }

        let myIndex = nodes.count
        parentIndices.append(parent)
        if spec.isSpecified { frameByIndex[myIndex] = spec }
        if !padding.isZero { paddingByIndex[myIndex] = padding }
        switch node {
        case let n as VStackNode:
            nodes.append(.vstack(VStackDescriptor(
                alignment: n.alignment.rawValue, spacing: n.spacing,
                layoutHash: n.layoutHash, appearanceHash: n.appearanceHash)))
            for child in n.children { visit(child, parent: myIndex) }
        case let n as HStackNode:
            nodes.append(.hstack(HStackDescriptor(
                alignment: n.alignment.rawValue, spacing: n.spacing,
                layoutHash: n.layoutHash, appearanceHash: n.appearanceHash)))
            for child in n.children { visit(child, parent: myIndex) }
        case let n as ZStackNode:
            nodes.append(.zstack(ZStackDescriptor(
                alignment: n.alignment.rawValue,
                layoutHash: n.layoutHash, appearanceHash: n.appearanceHash)))
            for child in n.children { visit(child, parent: myIndex) }
        case let n as DecoratedNode:
            nodes.append(.decorated(DecorationDescriptor(
                background: n.background, overlayAlignment: n.overlay == nil ? nil : n.overlayAlignment,
                layoutHash: n.layoutHash, appearanceHash: n.appearanceHash)))
            visit(n.content, parent: myIndex)
            if let overlay = n.overlay { visit(overlay, parent: myIndex) }
        case let n as FlowStackNode:
            nodes.append(.flow(FlowStackDescriptor(
                alignment: n.alignment, spacing: n.spacing, lineSpacing: n.lineSpacing,
                layoutHash: n.layoutHash, appearanceHash: n.appearanceHash)))
            for child in n.children { visit(child, parent: myIndex) }
        case let n as IconNode:
            nodes.append(.icon(n.descriptor))
        case let n as SpacerNode:
            nodes.append(.spacer(n.minLength ?? 0))
        case let n as TextNode:
            sawText = true
            blockID = blockID ?? n.blockID
            nodes.append(.text(TextDescriptor(
                content: n.content, font: n.font, color: n.color,
                lineLimit: n.lineLimit, lineBreakMode: n.lineBreakMode.rawValue,
                underlineStyle: n.underlineStyle.rawValue, strikethroughStyle: n.strikethroughStyle.rawValue,
                kerning: n.kerning, lineSpacing: n.lineSpacing,
                contentSizeCategory: contentSizeCategory,
                runs: n.runs,
                leadingBarColor: n.leadingBarColor, leadingBarWidth: n.leadingBarWidth, leadingBarGap: n.leadingBarGap,
                ruleColor: n.ruleColor,
                alignment: n.alignment, maxWidthFraction: n.maxWidthFraction,
                layoutHash: combineHash(n.layoutHash, contentSizeCategory), appearanceHash: n.appearanceHash,
                backgroundChrome: n.backgroundChrome, readMore: n.readMore)))
        case let n as AsyncImageNode:
            nodes.append(.image(ImageDescriptor(
                url: n.url, aspectRatio: n.aspectRatio,
                contentMode: n.contentMode.rawValue, cornerRadius: n.cornerRadius,
                layoutHash: n.layoutHash, appearanceHash: n.appearanceHash,
                thumbnailData: n.thumbnailData, blurHash: n.blurHash,
                customPlaceholderPayload: n.customPlaceholderPayload)))
        case let n as AsyncVideoNode:
            nodes.append(.video(VideoDescriptor(
                url: n.url, autoplayThreshold: n.autoplay.threshold,
                muted: n.muted, loopEnabled: n.loop,
                layoutHash: n.layoutHash, appearanceHash: n.appearanceHash,
                posterURL: n.posterURL, aspectRatio: n.aspectRatio,
                contentMode: n.contentMode.rawValue, cornerRadius: n.cornerRadius,
                thumbnailData: n.thumbnailData, blurHash: n.blurHash)))
        case let n as LiveLayerNode:
            nodes.append(.live(n.descriptor))
#if canImport(UIKit)
        case let n as HostingNode:
            nodes.append(.hosting(n.descriptor))
#endif
        case let n as AsyncGIFNode:
            nodes.append(.gif(GIFDescriptor(
                url: n.url, loopCount: n.loopCount, autoplay: n.autoplay,
                layoutHash: n.layoutHash, appearanceHash: n.appearanceHash,
                aspectRatio: n.aspectRatio, contentMode: n.contentMode.rawValue,
                cornerRadius: n.cornerRadius,
                thumbnailData: n.thumbnailData, blurHash: n.blurHash)))
        default:
            // Unknown user-defined RenderNode types are not supported in Phase 1 — use RenderView.
            assertionFailure("flatten: unknown DSL node \(type(of: node)) — add a case to visit(_:parent:)")
            nodes.append(.spacer(0))
        }
        if let blockID { blockIDByIndex[myIndex] = blockID }
        if let actionID { actionIDByIndex[myIndex] = actionID }
        if let animation { animationByIndex[myIndex] = animation }
    }

    visit(root, parent: -1)

    // nil (not an all-`.unspecified` array) when nothing in the tree was framed — the zero-cost
    // unframed path NodeTable.frame(at:) and measureNode rely on: no allocation, one nil-check branch.
    let frames: [FrameSpec]? = frameByIndex.isEmpty
        ? nil
        : (0..<nodes.count).map { frameByIndex[$0] ?? .unspecified }
    let blockIDs = (0..<nodes.count).map { blockIDByIndex[$0] }
    let actionIDs = (0..<nodes.count).map { actionIDByIndex[$0] }
    let animations: [NodeAnimationBinding?]? = animationByIndex.isEmpty
        ? nil
        : (0..<nodes.count).map { animationByIndex[$0] }
    let paddings: [PaddingSpec]? = paddingByIndex.isEmpty
        ? nil
        : (0..<nodes.count).map { paddingByIndex[$0] ?? .zero }

    // sawText gate: a category-blind tree must keep byte-identical layoutHash across categories, or
    // classify()'s tier-1 fast path misses on every Dynamic Type change and misclassifies as `.media`.
    let tableLayoutHash = sawText ? combineHash(root.layoutHash, contentSizeCategory) : root.layoutHash

    return NodeTable(
        itemID: itemID,
        nodes: nodes,
        parentIndices: parentIndices,
        layoutHash: tableLayoutHash,
        appearanceHash: root.appearanceHash,
        frames: frames,
        blockIDs: blockIDs,
        actionIDs: actionIDs,
        paddings: paddings,
        animations: animations
    )
}

/// Combines a DSL-level layoutHash with the Dynamic Type category `flatten()` was called with.
/// Used for both the table's top-level layoutHash (gated by `sawText`) and each `.text` node's
/// own `TextDescriptor.layoutHash`.
///
/// `.unspecified` is a true identity transform — returns `layoutHash` verbatim, so callers that
/// never opt into Dynamic Type get byte-identical output.
private func combineHash(_ layoutHash: Int, _ category: VContentSizeCategory) -> Int {
    guard category != .unspecified else { return layoutHash }
    var h = Hasher()
    h.combine(layoutHash)
    h.combine(category)
    return h.finalize()
}
