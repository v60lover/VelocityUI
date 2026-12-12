// Fragment.swift

import Foundation
import CoreGraphics

// MARK: - Types

public enum FragmentContent: Sendable {
    case image(ImageDescriptor)
    case text(TextDescriptor)
    /// A local icon, rasterized synchronously by the cell. See `IconNode`.
    case icon(IconDescriptor)
    /// A pre-rounded background behind a text row — synthesized by `extractFragments` from
    /// `.roundedBackground(cornerRadius:color:)` (e.g. a chat bubble), not present in `NodeTable`.
    case roundedBackground(RoundedBackgroundDescriptor)
    /// A video: the cell hosts a poster plus the controller's `AVPlayerLayer`. See `VideoDescriptor`.
    case video(VideoDescriptor)
    /// An animated GIF: the cell hosts a poster, then frames from `GIFPlaybackDriver`. See `GIFDescriptor`.
    case gif(GIFDescriptor)
    /// A live layer: the cell hosts a poster, plus a live `CALayer` tree while it plays. See `LiveLayerDescriptor`.
    case live(LiveLayerDescriptor)
    /// Spacer, hosting — frame only, no renderable content.
    case geometry
}

/// A flat render instruction produced by extractFragments.
///
/// `id` is the node's index in `NodeTable.nodes` — stays stable across re-measures,
/// so `RenderCell` can route `applyContent(id:image:)` to the right sublayer without
/// re-scanning the layout tree. Array order = z-order (back to front), like ZStack.
public struct Fragment: Sendable {
    public let id: Int
    /// Optional stable identity propagated from a `.renderID(...)` modifier.
    public let blockID: BlockID?
    public let content: FragmentContent
    /// Absolute frame in cell coordinates (origin relative to the cell's top-left corner).
    public let frame: CGRect
    /// Text only: the column the text was measured in; raster and hit testing wrap at it.
    public let textColumnWidth: CGFloat?

    public init(id: Int, blockID: BlockID? = nil, content: FragmentContent, frame: CGRect, textColumnWidth: CGFloat? = nil) {
        self.id = id
        self.blockID = blockID
        self.content = content
        self.frame = frame
        self.textColumnWidth = textColumnWidth
    }
}

/// Walks a `ResolvedLayout` tree with its `NodeTable` and flattens it into an ordered
/// list of `Fragment`s with absolute frames in cell coordinates. Containers (vstack/
/// hstack/zstack) produce no fragment of their own, just resolve child coordinates;
/// leaves each produce one.
public nonisolated func extractFragments(table: NodeTable, layout: ResolvedLayout) -> [Fragment] {
    var result: [Fragment] = []
    // clip starts nil — an unframed tree never sets one, so output for unframed rows
    // is unchanged from before clipping was added.
    collectFragments(table: table, layout: layout, parentOrigin: .zero, clip: nil, into: &result)
    return result
}

/// True when some image in `new` is missing from `old` or paints differently (e.g. a new
/// `cornerRadius`), i.e. when an appearance change needs an image fetch at all.
nonisolated func imageAppearanceChanged(from old: [Fragment], to new: [Fragment]) -> Bool {
    var oldImages: [Int: Int] = [:]
    for fragment in old { if case .image(let d) = fragment.content { oldImages[fragment.id] = d.appearanceHash } }
    return new.contains { fragment in
        guard case .image(let d) = fragment.content else { return false }
        return oldImages[fragment.id] != d.appearanceHash
    }
}

// MARK: - Private

/// `clip`, when set, is an absolute rect every descendant fragment must be intersected
/// with before it's emitted. It's set when crossing a framed container and only ever
/// narrows going deeper.
///
/// Why we need this: an unframed leaf (e.g. an image sized by its own aspect ratio) can
/// measure larger than its framed container's slot, and nothing else clamps it. Since
/// `RenderCell` never sets `masksToBounds`, an unclipped leaf paints past the cell edge
/// and over neighboring cells — visible as a glitch on scroll-up. This clips the emitted
/// `CGRect` itself; it doesn't crop pixels, so `contentMode` still governs the drawing.
private nonisolated func collectFragments(
    table: NodeTable,
    layout: ResolvedLayout,
    parentOrigin: CGPoint,
    clip: CGRect?,
    into result: inout [Fragment]
) {
    let nodeIndex = layout.nodeIndex
    guard nodeIndex >= 0, nodeIndex < table.nodes.count else { return }

    // Frames are stored relative to this node's local origin — shift by parentOrigin
    // to get cell-absolute coordinates.
    let absoluteFrame = layout.totalFrame.offsetBy(dx: parentOrigin.x, dy: parentOrigin.y)

    // contentFrame is set when `.frame()` aligned/clamped a leaf within a slot that
    // differs from totalFrame; nil (falls back to totalFrame) in the common unframed
    // case. Containers never set it — they express framing via `children` instead — so
    // it's unused on the container branch below.
    let drawFrame = (layout.contentFrame ?? layout.totalFrame).offsetBy(dx: parentOrigin.x, dy: parentOrigin.y)

    // Intersect against the inherited clip and drop the fragment if fully clipped —
    // an empty rect means "nothing to paint here", not a degenerate Fragment.
    func clipped(_ base: CGRect) -> CGRect? {
        var frame = base
        if let clip { frame = frame.intersection(clip) }
        guard !frame.isNull, !frame.isEmpty else { return nil }
        return frame
    }
    func clippedFrame() -> CGRect? { clipped(drawFrame) }
    func appendLeaf(_ content: FragmentContent) {
        guard let frame = clippedFrame() else { return }
        result.append(Fragment(
            id: nodeIndex, blockID: table.blockID(at: nodeIndex), content: content, frame: frame,
            textColumnWidth: layout.textColumnWidth))
    }

    switch table.nodes[nodeIndex] {
    case .image(let d):
        appendLeaf(.image(d))
    case .icon(let d):
        appendLeaf(.icon(d))
    case .text(let d):
        // A row can carry its own pre-rounded backing layer (e.g. a chat bubble) -- synthesize
        // it directly behind the text fragment. The background uses the outer `absoluteFrame`
        // (= totalFrame, the bubble box); the text leaf below uses `clippedFrame()` (= drawFrame,
        // the padding-inset contentFrame when backgroundChrome.padding is non-zero).
        // With `.padding()` the box also holds the padding, so the bubble is rebuilt around the
        // text instead; unpadded, the two are the same rect.
        let bubble = table.padding(at: nodeIndex).isZero
            ? absoluteFrame
            : d.backgroundChrome.map { chrome in
                CGRect(
                    x: drawFrame.minX - chrome.padding.leading, y: drawFrame.minY - chrome.padding.top,
                    width: drawFrame.width + chrome.padding.horizontal, height: drawFrame.height + chrome.padding.vertical)
            } ?? absoluteFrame
        if let chrome = d.backgroundChrome, let frame = clipped(bubble) {
            result.append(Fragment(
                id: textBackgroundFragmentID(nodeIndex: nodeIndex),
                blockID: textBackgroundBlockID(owner: table.blockID(at: nodeIndex), nodeIndex: nodeIndex),
                content: .roundedBackground(RoundedBackgroundDescriptor(cornerRadius: chrome.cornerRadius, color: chrome.color)),
                frame: frame
            ))
        }
        appendLeaf(.text(d))
    case .video(let d):
        appendLeaf(.video(d))
    case .live(let d):
        appendLeaf(.live(d))
    case .gif(let d):
        appendLeaf(.gif(d))
    case .spacer, .hosting, .shelf:
        appendLeaf(.geometry)
    case .vstack, .hstack, .zstack, .decorated, .flow:
        // The background covers the content child's box, not the row's frame: a `.padding()` or
        // `.frame()` written outside `.background()` folds into this row and must stay unpainted.
        if case .decorated(let d) = table.nodes[nodeIndex], let background = d.background,
           let frame = clipped((layout.children.first?.totalFrame ?? layout.totalFrame)
            .offsetBy(dx: absoluteFrame.minX, dy: absoluteFrame.minY)) {
            result.append(Fragment(
                id: nodeIndex, blockID: table.blockID(at: nodeIndex),
                content: .roundedBackground(background), frame: frame))
        }
        // A framed container narrows the clip to its own slot; an unframed one
        // passes the inherited clip through unchanged.
        var childClip = clip
        if table.frame(at: nodeIndex).isSpecified {
            childClip = clip.map { $0.intersection(absoluteFrame) } ?? absoluteFrame
        }
        // Children are already alignment-shifted within this container's local space, so pass
        // absoluteFrame.origin as parentOrigin.
        for child in layout.children {
            collectFragments(table: table, layout: child, parentOrigin: absoluteFrame.origin, clip: childClip, into: &result)
        }
    }
}

/// Positional fallback when the text row has no stable `BlockID`.
struct PositionalTextBackgroundID: Hashable, Sendable {
    let nodeIndex: Int
}

struct OwnedTextBackgroundID: Hashable, Sendable {
    let owner: BlockID
}

/// Stable owners keep their background identity across sibling insertions.
func textBackgroundBlockID(owner: BlockID?, nodeIndex: Int) -> BlockID {
    if let owner {
        return BlockID(OwnedTextBackgroundID(owner: owner))
    }
    return BlockID(PositionalTextBackgroundID(nodeIndex: nodeIndex))
}

/// Synthetic id for a text row's background fragment: negative, so disjoint from real
/// `NodeTable` indices.
func textBackgroundFragmentID(nodeIndex: Int) -> Int { -(nodeIndex * 4 + 4) }
