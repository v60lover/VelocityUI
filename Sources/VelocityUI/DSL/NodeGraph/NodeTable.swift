// NodeTable.swift

import Foundation
import CoreGraphics

// MARK: - Sendable descriptors (Layer 1 → Layer 2 boundary)

/// Sendable font descriptor. Wraps UIFont parameters without importing UIKit
/// into the value-type layer. Converted to UIFont only inside TextMeasurementContext.
public struct VFontDescriptor: Sendable, Hashable {
    public let size: CGFloat
    public let weight: Int  // raw value of UIFont.Weight for Sendable conformance
    /// Custom font family name, as passed to `UIFont(name:size:)`. nil = system font.
    /// If the named font can't be loaded, TextRasteriser falls back to the system font
    /// deterministically — never crashes.
    public let family: String?
    /// Symbolic traits (e.g. italic). See VFontTraits.
    public let traits: VFontTraits

    public init(size: CGFloat, weight: Int, family: String? = nil, traits: VFontTraits = []) {
        self.size = size
        self.weight = weight
        self.family = family
        self.traits = traits
    }
}

/// Sendable substitute for UIFontDescriptor.SymbolicTraits — keeps VFontDescriptor UIKit-free.
/// Converted to the real UIKit type only inside TextRasteriser.swift.
public struct VFontTraits: OptionSet, Sendable, Hashable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let italic = VFontTraits(rawValue: 1 << 0)
}

/// Sendable substitute for UIContentSizeCategory — keeps TextDescriptor UIKit-free at the
/// value-type layer; converts to/from the real UIKit type only inside TextRasteriser.swift.
///
/// `.unspecified` short-circuits before `UIFontMetrics` is ever called, so `resolvedFont`
/// returns the declared point size verbatim. This matters because passing `.unspecified`
/// itself INTO `UIFontMetrics` silently falls back to a hidden global read
/// (`UIApplication.shared.preferredContentSizeCategory`), banned in nonisolated helpers
/// (CLAUDE.md §4) — so every caller that never opts in stays byte-identical to before.
public enum VContentSizeCategory: Sendable, Hashable {
    case unspecified
    case extraSmall
    case small
    case medium
    case large
    case extraLarge
    case extraExtraLarge
    case extraExtraExtraLarge
    case accessibilityMedium
    case accessibilityLarge
    case accessibilityExtraLarge
    case accessibilityExtraExtraLarge
    case accessibilityExtraExtraExtraLarge
}

/// Sendable color descriptor. RGBA components, display-P3 assumed.
public struct VColorDescriptor: Sendable, Hashable {
    public let red: CGFloat
    public let green: CGFloat
    public let blue: CGFloat
    public let alpha: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

/// flatten() always passes the real layoutHash/appearanceHash from the corresponding DSL node.
/// There is no defaulted-zero init — hand-built test fixtures must go through the explicit
/// `.test(...)` factory in the test target so the sentinel stays greppable, never silently
/// reachable from production code.
public struct VStackDescriptor: Sendable {
    public let alignment: Int  // raw HorizontalAlignment
    public let spacing: CGFloat
    public let layoutHash: Int
    public let appearanceHash: Int

    public init(alignment: Int, spacing: CGFloat, layoutHash: Int, appearanceHash: Int) {
        self.alignment = alignment
        self.spacing = spacing
        self.layoutHash = layoutHash
        self.appearanceHash = appearanceHash
    }
}

public struct HStackDescriptor: Sendable {
    public let alignment: Int  // raw VerticalAlignment
    public let spacing: CGFloat
    public let layoutHash: Int
    public let appearanceHash: Int

    public init(alignment: Int, spacing: CGFloat, layoutHash: Int, appearanceHash: Int) {
        self.alignment = alignment
        self.spacing = spacing
        self.layoutHash = layoutHash
        self.appearanceHash = appearanceHash
    }
}

public struct ZStackDescriptor: Sendable {
    public let alignment: Int  // raw Alignment
    public let layoutHash: Int
    public let appearanceHash: Int

    public init(alignment: Int, layoutHash: Int, appearanceHash: Int) {
        self.alignment = alignment
        self.layoutHash = layoutHash
        self.appearanceHash = appearanceHash
    }
}

/// One styled span within a multi-run `TextDescriptor`, in document order. `length` is the
/// number of UTF-16 units this run consumes from `TextDescriptor.content`; run lengths should
/// sum to `content.utf16.count`.
///
/// Producers folding runs into a hash: `length`/`font` affect layout, the rest is paint-only —
/// same split as `TextNode.layoutHash`/`appearanceHash`.
public struct TextRun: Sendable, Hashable {
    public let length: Int
    public let font: VFontDescriptor
    public let color: VColorDescriptor
    /// Raw NSUnderlineStyle.rawValue. 0 = no underline.
    public let underlineStyle: Int
    /// Raw NSUnderlineStyle.rawValue, applied as strikethrough. 0 = none.
    public let strikethroughStyle: Int
    /// Drawn into the bitmap as a `.backgroundColor` attribute — never a CALayer cornerRadius.
    public let backgroundColor: VColorDescriptor?
    /// Drawn as an `.link` attribute; a tap on it reaches `onLinkTap`.
    public let linkURL: URL?
    /// Makes the span tappable like an `.action` node (e.g. an @mention or #hashtag): a tap on it
    /// reaches `onNodeTap` with this id. Never drawn and not part of `layoutHash`/`appearanceHash`,
    /// so changing only the id causes no relayout or repaint. Wins over `linkURL` if both are set.
    public let action: ActionID?

    public init(
        length: Int,
        font: VFontDescriptor,
        color: VColorDescriptor,
        underlineStyle: Int = 0,
        strikethroughStyle: Int = 0,
        backgroundColor: VColorDescriptor? = nil,
        linkURL: URL? = nil,
        action: ActionID? = nil
    ) {
        self.length = length
        self.font = font
        self.color = color
        self.underlineStyle = underlineStyle
        self.strikethroughStyle = strikethroughStyle
        self.backgroundColor = backgroundColor
        self.linkURL = linkURL
        self.action = action
    }
}

public struct TextDescriptor: Sendable {
    public let content: String
    public let font: VFontDescriptor
    public let color: VColorDescriptor
    public let lineLimit: Int?
    public let lineBreakMode: Int  // raw NSLineBreakMode
    /// Raw NSUnderlineStyle.rawValue. 0 = no underline.
    public let underlineStyle: Int
    /// Raw NSUnderlineStyle.rawValue, applied as strikethrough. 0 = none.
    public let strikethroughStyle: Int
    /// Extra tracking added to NSAttributedString.Key.kern, in points. 0 = the font's
    /// own default kerning (no attribute is set — see TextRasteriser.makeAttributes()).
    public let kerning: CGFloat
    /// Extra spacing between lines, in points. 0 = no adjustment.
    public let lineSpacing: CGFloat
    /// Dynamic Type category `resolvedFont` scales against via `UIFontMetrics`. `.unspecified` (the
    /// default) skips scaling entirely. `flatten()` is the only production writer of a non-default
    /// value, and folds it into `layoutHash` so a category change misses `LayoutCache` and re-measures.
    public let contentSizeCategory: VContentSizeCategory
    /// Ordered per-span styling within `content`. Empty (the default) is the legacy single-style
    /// path — `font`/`color`/etc. apply to the whole string. Non-empty runs are applied
    /// left-to-right, each consuming `TextRun.length` UTF-16 units of `content`.
    public let runs: [TextRun]
    /// Fill for a vertical bar drawn into the raster along the text's left edge (e.g. a quote
    /// block). `nil` (the default) draws no bar. Paint-only — folds into `appearanceHash`,
    /// never `layoutHash`.
    public let leadingBarColor: VColorDescriptor?
    /// Bar thickness in points. Ignored when `leadingBarColor` is nil. Reserves this much space
    /// (plus `leadingBarGap`) on the left via `NSParagraphStyle.headIndent`/`firstLineHeadIndent`,
    /// so it affects wrap and folds into `layoutHash`.
    public let leadingBarWidth: CGFloat
    /// Blank space between the bar and the text's left edge, in points. Same layout-affecting
    /// contract as `leadingBarWidth`.
    public let leadingBarGap: CGFloat
    /// Fill for a horizontal rule drawn across the full raster width (e.g. a divider
    /// row). `nil` (the default) draws no rule. Paint-only — folds into `appearanceHash`,
    /// never `layoutHash`. Its presence also tells `measureNode`'s `.text` case to pin this
    /// block's width to the proposed container width instead of the text's own (near-zero,
    /// single-space) intrinsic width — see `LayoutEngine.swift`.
    public let ruleColor: VColorDescriptor?
    /// Horizontal alignment of this text's row within its container. `.leading` (the default)
    /// matches existing rows. Layout-affecting — folds into `layoutHash`. Mirrors `TextNode.alignment`.
    public let alignment: VHorizontalAlignment
    /// Fraction (0...1) of the container's proposed width this row may occupy. `1.0` (the
    /// default) matches existing rows. Layout-affecting — folds into `layoutHash`. Mirrors
    /// `TextNode.maxWidthFraction`.
    public let maxWidthFraction: Double
    public let layoutHash: Int
    public let appearanceHash: Int
    /// Pre-rounded background chrome for this text row's backing layer (e.g. a chat bubble).
    /// Internal — only `Flattener` sets this (threaded from `TextNode.backgroundChrome`); the
    /// public init always defaults it to `nil`. `extractFragments` synthesizes a
    /// `.roundedBackground` fragment directly behind this text's own frame when set.
    let backgroundChrome: TextBackgroundChrome?
    /// "… more" token, resolved per wrap width by `applyingReadMore(wrapWidth:)`. Internal —
    /// only `Flattener` sets it.
    let readMore: ReadMoreToken?

    /// Public and memberwise on purpose: `rasterizeText(_:size:scale:)` and
    /// `TextMeasurementContext.measure(_:width:)` are public entry points taking a TextDescriptor,
    /// so callers outside this module need a way to build one directly.
    public init(
        content: String,
        font: VFontDescriptor,
        color: VColorDescriptor,
        lineLimit: Int?,
        lineBreakMode: Int,
        underlineStyle: Int = 0,
        strikethroughStyle: Int = 0,
        kerning: CGFloat = 0,
        lineSpacing: CGFloat = 0,
        contentSizeCategory: VContentSizeCategory = .unspecified,
        runs: [TextRun] = [],
        leadingBarColor: VColorDescriptor? = nil,
        leadingBarWidth: CGFloat = 0,
        leadingBarGap: CGFloat = 0,
        ruleColor: VColorDescriptor? = nil,
        alignment: VHorizontalAlignment = .leading,
        maxWidthFraction: Double = 1.0,
        layoutHash: Int,
        appearanceHash: Int
    ) {
        self.init(
            content: content, font: font, color: color, lineLimit: lineLimit, lineBreakMode: lineBreakMode,
            underlineStyle: underlineStyle, strikethroughStyle: strikethroughStyle,
            kerning: kerning, lineSpacing: lineSpacing, contentSizeCategory: contentSizeCategory, runs: runs,
            leadingBarColor: leadingBarColor, leadingBarWidth: leadingBarWidth, leadingBarGap: leadingBarGap,
            ruleColor: ruleColor, alignment: alignment, maxWidthFraction: maxWidthFraction,
            layoutHash: layoutHash, appearanceHash: appearanceHash, backgroundChrome: nil
        )
    }

    init(
        content: String,
        font: VFontDescriptor,
        color: VColorDescriptor,
        lineLimit: Int?,
        lineBreakMode: Int,
        underlineStyle: Int = 0,
        strikethroughStyle: Int = 0,
        kerning: CGFloat = 0,
        lineSpacing: CGFloat = 0,
        contentSizeCategory: VContentSizeCategory = .unspecified,
        runs: [TextRun] = [],
        leadingBarColor: VColorDescriptor? = nil,
        leadingBarWidth: CGFloat = 0,
        leadingBarGap: CGFloat = 0,
        ruleColor: VColorDescriptor? = nil,
        alignment: VHorizontalAlignment = .leading,
        maxWidthFraction: Double = 1.0,
        layoutHash: Int,
        appearanceHash: Int,
        backgroundChrome: TextBackgroundChrome?,
        readMore: ReadMoreToken? = nil
    ) {
        self.content = content
        self.font = font
        self.color = color
        self.lineLimit = lineLimit
        self.lineBreakMode = lineBreakMode
        self.underlineStyle = underlineStyle
        self.strikethroughStyle = strikethroughStyle
        self.kerning = kerning
        self.lineSpacing = lineSpacing
        self.contentSizeCategory = contentSizeCategory
        self.runs = runs
        self.leadingBarColor = leadingBarColor
        self.leadingBarWidth = leadingBarWidth
        self.leadingBarGap = leadingBarGap
        self.ruleColor = ruleColor
        self.alignment = alignment
        self.maxWidthFraction = maxWidthFraction
        self.layoutHash = layoutHash
        self.appearanceHash = appearanceHash
        self.backgroundChrome = backgroundChrome
        self.readMore = readMore
    }
}

/// Background fill for a pre-rounded container chrome: a text row's
/// `.roundedBackground(cornerRadius:color:)` (e.g. a chat bubble). Rasterized once as a small
/// template and stretched via `contentsCenter`. Geometry lives on the owning `Fragment`.
public struct RoundedBackgroundDescriptor: Sendable, Equatable {
    public let cornerRadius: CGFloat
    public let color: VColorDescriptor

    public init(cornerRadius: CGFloat, color: VColorDescriptor) {
        self.cornerRadius = cornerRadius
        self.color = color
    }
}

public struct ImageDescriptor: Sendable {
    public let url: URL?
    public let aspectRatio: CGFloat?
    public let contentMode: Int  // raw ContentMode
    public let cornerRadius: CGFloat  // decode-time rounding — never set on CALayer
    public let layoutHash: Int
    public let appearanceHash: Int
    /// Small (~4KB) JPEG bytes for a decode-guaranteed first paint. Takes precedence
    /// over `blurHash` when both are set. See AsyncImageNode.placeholder(thumbnail:).
    public let thumbnailData: Data?
    /// Compact BlurHash string, decoded when `thumbnailData` is nil.
    /// See AsyncImageNode.placeholder(blurHash:).
    public let blurHash: String?
    /// Consumer-supplied placeholder payload, tried when both `thumbnailData` and
    /// `blurHash` are nil or fail to decode. Only a custom `PlaceholderRenderer` injected
    /// via `RenderEnvironment` interprets this — the built-in `DefaultPlaceholderRenderer`
    /// returns nil for it. See AsyncImageNode.placeholder(custom:).
    public let customPlaceholderPayload: AnyPlaceholderPayload?

    public init(
        url: URL?,
        aspectRatio: CGFloat?,
        contentMode: Int,
        cornerRadius: CGFloat,
        layoutHash: Int,
        appearanceHash: Int,
        thumbnailData: Data? = nil,
        blurHash: String? = nil,
        customPlaceholderPayload: AnyPlaceholderPayload? = nil
    ) {
        self.url = url
        self.aspectRatio = aspectRatio
        self.contentMode = contentMode
        self.cornerRadius = cornerRadius
        self.layoutHash = layoutHash
        self.appearanceHash = appearanceHash
        self.thumbnailData = thumbnailData
        self.blurHash = blurHash
        self.customPlaceholderPayload = customPlaceholderPayload
    }
}

/// Flattened form of `HostingNode`. The builder travels as a value; only the main actor calls it.
public struct HostingDescriptor: Sendable {
    /// nil for geometry-only slots built directly in tests.
    let content: HostedContentBox?
    let hostedSize: HostedSize
    let verticalScroll: HostedVerticalScroll
    public let layoutHash: Int
    public let appearanceHash: Int

    /// The fixed size, or zero width for a fill-width slot (resolved at layout).
    public var size: CGSize { hostedSize.resolved(proposedWidth: 0) }

    init(content: HostedContentBox?, hostedSize: HostedSize, verticalScroll: HostedVerticalScroll = .feed,
         layoutHash: Int, appearanceHash: Int) {
        self.content = content
        self.hostedSize = hostedSize
        self.verticalScroll = verticalScroll
        self.layoutHash = layoutHash
        self.appearanceHash = appearanceHash
    }

    init(size: CGSize, layoutHash: Int, appearanceHash: Int) {
        self.init(content: nil, hostedSize: .fixed(size), layoutHash: layoutHash, appearanceHash: appearanceHash)
    }
}

// MARK: - NodeKind

/// Flat enum — no existential, no heap alloc per node.
/// switch is O(1) with no witness table dispatch.
/// All associated values are Sendable value types.
public enum NodeKind: Sendable {
    case vstack(VStackDescriptor)
    case hstack(HStackDescriptor)
    case zstack(ZStackDescriptor)
    case spacer(CGFloat)
    case text(TextDescriptor)
    case image(ImageDescriptor)
    case icon(IconDescriptor)
    case gif(GIFDescriptor)
    case video(VideoDescriptor)
    case live(LiveLayerDescriptor)
    case hosting(HostingDescriptor)
    case shelf(ShelfDescriptor)
    case decorated(DecorationDescriptor)
    case flow(FlowStackDescriptor)
}

// MARK: - NodeTable

/// Flat, index-based representation of a DSL node tree. Created once on @MainActor from a
/// RenderNode tree; passed by value across all layer boundaries — no existentials past this point.
///
/// `itemID` is `AnyHashable` so it can be a Set/Dictionary key for the differ and cell-recycling
/// layer. `AnyHashable` isn't stdlib-Sendable, hence `nonisolated(unsafe)` — safe because the
/// generic init constrains ID to `Hashable & Sendable`, so the boxed payload is always Sendable.
public struct NodeTable: Sendable {
    // See struct-level doc for the full rationale on nonisolated(unsafe) here.
    nonisolated(unsafe) private let _itemID: AnyHashable

    public var itemID: AnyHashable {
        NodeTable._itemIDCounter += 1
        return _itemID
    }

    public let nodes: [NodeKind]
    public let parentIndices: [Int]  // parentIndices[i] = parent of node i; -1 for root
    public let layoutHash: Int
    public let appearanceHash: Int
    /// Optional stable identity for each flattened node, indexed identically to `nodes`.
    public let blockIDs: [BlockID?]
    /// Opaque per-node action identity from a `.action(_:)` modifier, indexed identically to
    /// `nodes`. Unlike `blockIDs`, duplicates are allowed — several nodes sharing one action id
    /// (e.g. a "reply" affordance repeated on many rows) is a legitimate shape. Lives only here,
    /// on the live per-item table — never enters `LayoutCache`/`Fragment`/`Block` (see
    /// `FeedScrollView+ActionHitTest.swift`'s lazy tap resolver, the only reader).
    public let actionIDs: [ActionID?]

    /// Parallel array of per-node `.frame()` specs, indexed identically to `nodes`. `nil` (not an
    /// all-`.unspecified` array) whenever no node in the tree was framed — the zero-cost unframed
    /// path: no allocation, and `frame(at:)` takes a single predicted `nil`-check branch. Populated
    /// by `flatten()` at the wrapped node's index.
    public let frames: [FrameSpec]?
    /// Per-node `.padding()` insets, indexed like `nodes`; `nil` when nothing is padded.
    public let paddings: [PaddingSpec]?
    /// Per-node `.animation(_:trigger:)` bindings, indexed like `nodes`; `nil` when nothing is
    /// animated. Like `actionIDs`, read from the live table only, never from cached fragments.
    public let animations: [NodeAnimationBinding?]?

    // Precomputed in init — turns the old O(n) scan in children(of:) into O(k). childIndices is a
    // contiguous array of child node indices grouped by parent; childRanges[i] is its slice for node i.
    // Insertion order (= DSL child order = z-order) is preserved because buildChildIndex iterates
    // parentIndices in node-index order, which equals DFS pre-order.
    private let childRanges: [Range<Int>]
    private let childIndices: [Int]

    /// Generic init: callers pass any Hashable & Sendable itemID; it is boxed to AnyHashable here.
    /// This is the only place AnyHashable boxing occurs — the rest of the stack reads itemID as AnyHashable.
    public init<ID: Hashable & Sendable>(
        itemID: ID,
        nodes: [NodeKind],
        parentIndices: [Int],
        layoutHash: Int,
        appearanceHash: Int,
        frames: [FrameSpec]? = nil,
        blockIDs: [BlockID?]? = nil,
        actionIDs: [ActionID?]? = nil,
        paddings: [PaddingSpec]? = nil,
        animations: [NodeAnimationBinding?]? = nil
    ) {
        self._itemID = AnyHashable(itemID)
        self.nodes = nodes
        self.parentIndices = parentIndices
        self.layoutHash = layoutHash
        self.appearanceHash = appearanceHash
        self.frames = frames
        self.paddings = paddings
        self.animations = animations?.count == nodes.count ? animations : nil
        self.blockIDs = NodeTable.sanitizedBlockIDs(blockIDs, nodeCount: nodes.count)
        self.actionIDs = NodeTable.sanitizedActionIDs(actionIDs, nodeCount: nodes.count)
        (childRanges, childIndices) = NodeTable.buildChildIndex(parentIndices: parentIndices)
    }

    /// Returns the indices of direct children of `nodeIndex` in insertion order.
    /// O(1) slice — no allocation, no linear scan. The backing buffer is shared with childIndices.
    public func children(of nodeIndex: Int) -> ArraySlice<Int> {
        guard nodeIndex >= 0, nodeIndex < childRanges.count else { return [] }
        return childIndices[childRanges[nodeIndex]]
    }

    /// Returns the `.frame()` spec recorded for `i`, or `.unspecified` when this table has no frames
    /// at all or `i` is out of bounds. Callers branch on `spec.isSpecified` rather than `frames == nil`
    /// so a bounds-safe default reads identically to "never framed".
    public func frame(at i: Int) -> FrameSpec {
        guard let frames, i >= 0, i < frames.count else { return .unspecified }
        return frames[i]
    }

    public func blockID(at i: Int) -> BlockID? {
        guard i >= 0, i < blockIDs.count else { return nil }
        return blockIDs[i]
    }

    public func animation(at i: Int) -> NodeAnimationBinding? {
        guard let animations, i >= 0, i < animations.count else { return nil }
        return animations[i]
    }

    public func actionID(at i: Int) -> ActionID? {
        guard i >= 0, i < actionIDs.count else { return nil }
        return actionIDs[i]
    }

    // MARK: - Private

    private static func buildChildIndex(parentIndices: [Int]) -> (ranges: [Range<Int>], indices: [Int]) {
        let n = parentIndices.count
        guard n > 0 else { return ([], []) }

        var childCount = [Int](repeating: 0, count: n)
        for p in parentIndices where p >= 0 { childCount[p] += 1 }

        var starts = [Int](repeating: 0, count: n)
        var total = 0
        for i in 0..<n { starts[i] = total; total += childCount[i] }

        var idx = [Int](repeating: 0, count: total)
        var cursor = starts
        for (i, p) in parentIndices.enumerated() where p >= 0 {
            idx[cursor[p]] = i
            cursor[p] += 1
        }

        let ranges = (0..<n).map { i in starts[i]..<(starts[i] + childCount[i]) }
        return (ranges, idx)
    }

    private static func sanitizedBlockIDs(_ proposed: [BlockID?]?, nodeCount: Int) -> [BlockID?] {
        guard var proposed, proposed.count == nodeCount else {
            return [BlockID?](repeating: nil, count: nodeCount)
        }
        var counts: [BlockID: Int] = [:]
        for case let id? in proposed { counts[id, default: 0] += 1 }
        let duplicates = counts.filter { $0.value > 1 }.map(\.key)
        if !duplicates.isEmpty {
            assertionFailure("Duplicate render IDs in one NodeTable")
            let duplicateSet = Set(duplicates)
            for index in proposed.indices where proposed[index].map(duplicateSet.contains) == true {
                proposed[index] = nil
            }
        }
        return proposed
    }

    private static func sanitizedActionIDs(_ proposed: [ActionID?]?, nodeCount: Int) -> [ActionID?] {
        guard let proposed, proposed.count == nodeCount else {
            return [ActionID?](repeating: nil, count: nodeCount)
        }
        return proposed
    }

}
