// HotCodeStreamStore.swift

#if canImport(UIKit)
import UIKit

/// Production-safe observability for `HotCodeStreamStore`, mirroring `ContentTransitionKind` --
/// routed through `RenderEnvironment.codeStreamObserver` instead of an XCTest-only counter.
public enum CodeStreamEventKind: Sendable, Equatable {
    /// One off-main tree-sitter parse of the whole sealed prefix was spawned.
    case parseCall
    /// One newly-sealed line received its own (plain, pre-color) raster tile.
    case sealedLineTileRasterized
    /// The unterminated trailing line was (re)rasterized.
    case partialLineRasterized
}

/// One frozen, never-redrawn-again composite covering a contiguous run of sealed lines (at most
/// `HotCodeStreamStore.chunkLineBudget`, except the still-growing last chunk). `CGImage` is
/// immutable after creation; this value only transports its pixels across tasks.
///
/// `identity` tags the chunk with the block's theme/scale (`CodeBodyRasterIdentity` used
/// directly as `TileIdentity`'s `Token`, per `ln1g.7`) and its own line range -- metadata for a
/// future per-tile consumer, not a cache key this type reads itself today. `CodeBodyChunk` is
/// also reused by `HotBlockRasterizer` for plain (non-code) hot-block tiles, which have no
/// code-raster identity to report -- `nil` there, never fabricated.
struct CodeBodyChunk: @unchecked Sendable {
    let image: CGImage?
    let size: CGSize
    let identity: TileIdentity<CodeBodyRasterIdentity>?

    init(image: CGImage?, size: CGSize, identity: TileIdentity<CodeBodyRasterIdentity>? = nil) {
        self.image = image
        self.size = size
        self.identity = identity
    }
}

/// `CGImage` is immutable after creation; this value only transports its pixels across tasks.
///
/// `chunks` replaces a single monolithic sealed composite with an ordered list of fixed-size
/// frozen chunks plus one still-growing tail. Compositing a chunk costs O(chunkLineBudget), never
/// O(sealed line count), so `HotCodeStreamStore.append` stays flat in N regardless of how many
/// lines a block has already sealed.
struct CodeBodyLayerContent: @unchecked Sendable {
    let chunks: [CodeBodyChunk]
    let tailImage: CGImage?
    let tailSize: CGSize
    let sealedSize: CGSize

    /// `sealedSize` defaults to scanning `chunks` (O(chunk count)) when the caller has no cheaper
    /// source. `HotCodeStreamStore`'s own append/finalize/recolor call sites pass it explicitly
    /// from `state.maxWidth`/`state.sealedHeight`, which are already maintained incrementally, so
    /// those hot-path constructions stay O(1) instead of re-summing every chunk on every line seal.
    init(chunks: [CodeBodyChunk], tailImage: CGImage?, tailSize: CGSize, sealedSize: CGSize? = nil) {
        self.chunks = chunks
        self.tailImage = tailImage
        self.tailSize = tailSize
        self.sealedSize = sealedSize ?? CGSize(
            width: chunks.map(\.size.width).max() ?? 0,
            height: chunks.reduce(0) { $0 + $1.size.height }
        )
    }

    var totalSize: CGSize {
        CGSize(width: max(sealedSize.width, tailSize.width), height: sealedSize.height + tailSize.height)
    }
}

/// Per-`BlockKey` lifecycle owner for streaming a hot code block's body: per-line raster tiles
/// that freeze the moment they're colorized, a replaceable plain partial-line tile, and one
/// off-main tree-sitter parse per line-seal event. `@MainActor`, no locking -- touched only from
/// the synchronous scroll-adjacent content-append path, mirroring `HotBlockRasterizerStore`.
///
/// Keyed by `block.key` (not `codePartID(..., part: .codeBody)`) -- same convention as
/// `HotBlockRasterizerStore`, so the two stores' eviction sweeps stay parallel.
///
/// Two-layer delivery updates the sealed composite only when a line seals or recolors; tail-only
/// appends replace just their own small raster. The store also avoids re-splitting the whole block's text or
/// re-sums every tile's height on every token, it cancels stale off-main parses instead of letting
/// them race a remount, and it never colorizes more than a bounded chunk of lines in one MainActor
/// turn.
///
/// Split across three files, one responsibility per file:
/// - `HotCodeStreamStore.swift` (this file): state + the public `append`/`finalize`/`evict` API.
/// - `HotCodeStreamStore+Recolor.swift`: the off-main parse spawn + chunked recolor delivery.
/// - `HotCodeStreamStore+Rasterize.swift`: pure line-splitting/rasterization/compositing helpers.
@MainActor
public final class HotCodeStreamStore {
    final class State {
        var tiles: [CGImage?] = []
        var tileHeights: [CGFloat] = []
        var sealedLineTexts: [String] = []
        var coloredLineCount: Int = 0
        var maxWidth: CGFloat = 0
        /// Running sum of `tileHeights` -- maintained incrementally as lines seal so `append`
        /// never pays an O(line count) `reduce` per token. Colorizing a tile never changes its
        /// measured size (same font, same text, only color), so recolor never touches this.
        var sealedHeight: CGFloat = 0
        /// Frozen chunks (never redrawn once pushed here) covering `tiles[0..<hotChunkStartIndex]`.
        var sealedChunks: [CodeBodyChunk] = []
        /// First tile index not yet folded into `sealedChunks` -- the still-growing chunk starts here.
        var hotChunkStartIndex: Int = 0
        /// Composite of `tiles[hotChunkStartIndex...]` -- rebuilt (bounded by `chunkLineBudget`
        /// tiles) on every seal, never on the whole sealed range. `nil` once every sealed tile has
        /// been frozen into `sealedChunks` (nothing left in the hot chunk).
        var hotChunkComposite: CGImage?
        var hotChunkHeight: CGFloat = 0
        var themeGeneration: Int
        /// Bitmap pixels depend on display scale as well as theme -- mirrors
        /// `CodeBodyRasterIdentity`, which the sealed-cache path already keys on both.
        var scale: CGFloat
        var isDeferred: Bool = false
        var lastTailImage: CGImage?
        /// Exact point-space size paired with `lastTailImage` -- read atomically, never rebuilt
        /// from `maxWidth` (a short tail must not inherit the block's longest sealed line width).
        var lastTailSize: CGSize = .zero
        /// The unsealed suffix carried across calls -- `append` only re-scans text appended since
        /// `processedUTF8Count`, not the whole block, for new sealed lines.
        var tailText: String = ""
        /// UTF8 byte count of the raw content already folded into `sealedLineTexts` + `tailText`.
        var processedUTF8Count: Int = 0
        /// Bumped on every `reset` -- a spawned parse/recolor-chunk task captures this value and
        /// re-checks it after every `await`, so a task from a torn-down generation can never land
        /// on a state that has since been reset (theme/scale swap while still hot).
        var generation: Int = 0
        /// The in-flight off-main parse, or the in-flight chunked-recolor continuation -- exactly
        /// one at a time. Cancelled on `evict`/`reset` so a stale task can never outlive the entry
        /// it was spawned for and color a since-remounted block under the same key.
        var pendingTask: Task<Void, Never>?
        /// The `Task.detached` doing the actual tree-sitter parse inside `pendingTask`'s wrapper.
        /// Cancelling `pendingTask` alone does NOT propagate cancellation into an unstructured
        /// `Task.detached` -- it keeps running to completion regardless. Tracked separately so
        /// `evict`/`reset` can cancel it explicitly instead of leaving a superseded whole-prefix
        /// parse to burn CPU under a fast stream of line seals.
        var pendingDetachedTask: Task<[LineColorRuns], Never>?
        /// Bumped from the store's monotonic `touchCounter` on every `append`/`finalize` --
        /// an LRU-order proxy for `updateWindow`'s stranded-entry cap sweep (VelocityUI-whsy).
        var lastTouched: Int = 0

        init(themeGeneration: Int, scale: CGFloat) {
            self.themeGeneration = themeGeneration
            self.scale = scale
        }

        func reset(themeGeneration: Int, scale: CGFloat) {
            pendingTask?.cancel()
            pendingTask = nil
            pendingDetachedTask?.cancel()
            pendingDetachedTask = nil
            tiles = []
            tileHeights = []
            sealedLineTexts = []
            coloredLineCount = 0
            maxWidth = 0
            sealedHeight = 0
            sealedChunks = []
            hotChunkStartIndex = 0
            hotChunkComposite = nil
            hotChunkHeight = 0
            isDeferred = false
            lastTailImage = nil
            lastTailSize = .zero
            tailText = ""
            processedUTF8Count = 0
            self.themeGeneration = themeGeneration
            self.scale = scale
            generation += 1
        }

        /// Frozen chunks plus the still-growing hot chunk (omitted once it's empty) -- the
        /// delivery-ready chunk list in top-to-bottom order.
        var allChunks: [CodeBodyChunk] {
            guard hotChunkHeight > 0 else { return sealedChunks }
            let hotChunk = CodeBodyChunk(
                image: hotChunkComposite,
                size: CGSize(width: maxWidth, height: hotChunkHeight),
                identity: TileIdentity(
                    contentIdentity: CodeBodyRasterIdentity(themeGeneration: themeGeneration, scale: scale),
                    tileRange: TileRange(lowerBound: hotChunkStartIndex, upperBound: tiles.count)
                )
            )
            return sealedChunks + [hotChunk]
        }
    }

    /// Upper bound on how many lines one `deliverColorRuns` MainActor turn recolors + rasterizes +
    /// recomposites before yielding and continuing on the next turn. Without this, a parse that
    /// lands after adaptive defer (hundreds of sealed lines at once, e.g. via `finalize`) would
    /// recolor its entire coverage synchronously in a single callback and stall a frame.
    static let recolorChunkSize = 40

    /// Upper bound on how many sealed lines one frozen chunk covers. Bounds the canvas size of
    /// every `recomposite` call on the append/recolor path to O(chunkLineBudget), independent of
    /// how many lines the block has sealed overall.
    static let chunkLineBudget = 16

    var entries: [BlockKey: State] = [:]
    let adaptiveDeferLineThreshold: Int
    let strandedEntryCap: Int

    /// Last-declared working-range block keys (see `updateWindow`). An entry whose key is in
    /// this set is never evicted by the stranded-entry cap sweep, no matter how old.
    private(set) var windowKeys: Set<BlockKey> = []
    /// Monotonic counter bumped on every `append`/`finalize` -- cheaper than a full LRU linked
    /// list for the handful of entries this store ever holds; ties break in insertion order.
    private var touchCounter: Int = 0

    /// - Parameter adaptiveDeferLineThreshold: once a block's sealed line count exceeds this
    ///   value, intermediate per-line tree-sitter parses stop -- the block keeps streaming in
    ///   plain mono -- until `finalize(_:...)` runs exactly one final parse when the fence closes.
    ///   Default 300 matches this feature's acceptance criteria.
    /// - Parameter strandedEntryCap: upper bound on how many entries OUTSIDE the declared window
    ///   (`updateWindow`) may exist at once. A block that starts streaming, scrolls out of the
    ///   working range before its fence seals, and is never removed would otherwise strand its
    ///   tiles + composites for the life of the `RenderEnvironment` (VelocityUI-whsy). Default 3:
    ///   generous for a brief multi-message overlap, small enough to bound a long chat. Entries
    ///   inside the window are never counted against this cap.
    public init(adaptiveDeferLineThreshold: Int = 300, strandedEntryCap: Int = 3) {
        self.adaptiveDeferLineThreshold = adaptiveDeferLineThreshold
        self.strandedEntryCap = strandedEntryCap
    }

    func content(for key: BlockKey) -> CodeBodyLayerContent? {
        guard let state = entries[key] else { return nil }
        return CodeBodyLayerContent(
            chunks: state.allChunks,
            tailImage: state.lastTailImage,
            tailSize: state.lastTailSize,
            sealedSize: CGSize(width: state.maxWidth, height: state.sealedHeight)
        )
    }

    /// Appends `rawCode`'s current content (the block's full text so far) for `key`'s hot code
    /// block, returning separate sealed and tail layer content. Any newly sealed line gets an
    /// immediate plain tile (first-paint-before-highlighting); the tail is always plain. When new
    /// lines seal and the block isn't past `adaptiveDeferLineThreshold`, spawns one off-main
    /// tree-sitter parse of the whole sealed prefix; its result lands later via `onRecolor`.
    ///
    /// Bounded per token: only the text appended since the previous call is rescanned for new
    /// sealed lines (not the whole block), and total height is maintained incrementally.
    func append(
        _ key: BlockKey,
        rawCode: String,
        font: VFontDescriptor,
        theme: Theme,
        themeGeneration: Int,
        languageID: LanguageID,
        highlightRegistry: HighlightRegistry,
        scale: CGFloat,
        measure: @escaping (TextDescriptor, CGFloat) -> CGSize,
        eventObserver: (@Sendable (CodeStreamEventKind) -> Void)?,
        onRecolor: @MainActor @escaping (CodeBodyLayerContent) -> Void
    ) -> (height: CGFloat, content: CodeBodyLayerContent) {
        let state = entries[key] ?? State(themeGeneration: themeGeneration, scale: scale)
        entries[key] = state
        touchCounter += 1
        state.lastTouched = touchCounter
        if state.themeGeneration != themeGeneration || state.scale != scale {
            state.reset(themeGeneration: themeGeneration, scale: scale)
        }

        let rawUTF8Count = rawCode.utf8.count
        // Content only ever grows while hot. A shrink means the caller restarted this key's
        // content out from under the stream -- resync from scratch rather than underflow.
        if rawUTF8Count < state.processedUTF8Count {
            state.reset(themeGeneration: themeGeneration, scale: scale)
        }
        // `String.UTF8View` is only `BidirectionalCollection`, not `RandomAccessCollection` --
        // `dropFirst(state.processedUTF8Count)` would walk from the start every call, an
        // O(already-processed) cost that grows with the whole block, not the delta. `suffix(_:)`
        // on a bidirectional collection instead walks backward from `endIndex`, so this stays
        // O(delta) regardless of how much of the block has already been processed.
        let deltaByteCount = rawUTF8Count - state.processedUTF8Count
        let delta = deltaByteCount > 0
            ? String(decoding: rawCode.utf8.suffix(deltaByteCount), as: UTF8.self)
            : ""
        state.processedUTF8Count = rawUTF8Count

        let (newSealedLines, tail) = Self.splitSealedAndTail(state.tailText + delta)
        for line in newSealedLines {
            let (image, size) = Self.rasterizeLine(
                line, colorRuns: nil, font: font, theme: theme, scale: scale, measure: measure
            )
            state.tiles.append(image)
            state.tileHeights.append(size.height)
            state.sealedLineTexts.append(line)
            state.sealedHeight += size.height
            state.maxWidth = max(state.maxWidth, size.width)
            eventObserver?(.sealedLineTileRasterized)
        }
        let newLinesSealedThisCall = !newSealedLines.isEmpty
        state.tailText = tail

        let (tailImage, tailSize) = Self.rasterizeLine(
            tail, colorRuns: nil, font: font, theme: theme, scale: scale, measure: measure
        )
        eventObserver?(.partialLineRasterized)
        state.maxWidth = max(state.maxWidth, tailSize.width)
        state.lastTailImage = tailImage
        state.lastTailSize = tailSize

        if newLinesSealedThisCall {
            Self.updateChunks(state, scale: scale)
        }
        let totalHeight = state.sealedHeight + tailSize.height

        if newLinesSealedThisCall, !state.isDeferred {
            if state.tiles.count > adaptiveDeferLineThreshold {
                state.isDeferred = true
            } else {
                spawnParse(
                    key, state: state, coveredLineCount: state.sealedLineTexts.count,
                    font: font, theme: theme, languageID: languageID,
                    highlightRegistry: highlightRegistry, scale: scale, measure: measure,
                    eventObserver: eventObserver, onRecolor: onRecolor
                )
            }
        }

        return (totalHeight, CodeBodyLayerContent(
            chunks: state.allChunks,
            tailImage: tailImage,
            tailSize: tailSize,
            sealedSize: CGSize(width: state.maxWidth, height: state.sealedHeight)
        ))
    }

    /// Called when a code fence closes: the block's content is now fully known and won't grow
    /// further while hot. Folds any still-unsealed tail into one last sealed line, then --
    /// regardless of whether adaptive defer had already stopped intermediate parses -- spawns
    /// exactly one off-main parse covering every line not yet colorized.
    ///
    /// Returns the CURRENT composite synchronously: this reuses already-rasterized tiles and never
    /// runs tree-sitter or a whole-block rasterization inline, so the scroll-adjacent seal path
    /// never blocks on parsing a large block. The fully-colorized composite lands later via
    /// `onRecolor`, exactly like a hot-path recolor. `needsAsyncColorization` tells the caller
    /// whether that delivery is still coming (and therefore whether it's safe to `evict` this key
    /// immediately, or must wait for the delivery to fire first).
    func finalize(
        _ key: BlockKey,
        rawCode: String,
        font: VFontDescriptor,
        theme: Theme,
        themeGeneration: Int,
        languageID: LanguageID,
        highlightRegistry: HighlightRegistry,
        scale: CGFloat,
        measure: @escaping (TextDescriptor, CGFloat) -> CGSize,
        eventObserver: (@Sendable (CodeStreamEventKind) -> Void)?,
        onRecolor: @MainActor @escaping (CodeBodyLayerContent) -> Void
    ) -> (height: CGFloat, content: CodeBodyLayerContent, needsAsyncColorization: Bool) {
        let state = entries[key] ?? State(themeGeneration: themeGeneration, scale: scale)
        entries[key] = state
        touchCounter += 1
        state.lastTouched = touchCounter
        if state.themeGeneration != themeGeneration || state.scale != scale {
            state.reset(themeGeneration: themeGeneration, scale: scale)
        }

        let rawUTF8Count = rawCode.utf8.count
        if rawUTF8Count < state.processedUTF8Count {
            state.reset(themeGeneration: themeGeneration, scale: scale)
        }
        // `String.UTF8View` is only `BidirectionalCollection`, not `RandomAccessCollection` --
        // `dropFirst(state.processedUTF8Count)` would walk from the start every call, an
        // O(already-processed) cost that grows with the whole block, not the delta. `suffix(_:)`
        // on a bidirectional collection instead walks backward from `endIndex`, so this stays
        // O(delta) regardless of how much of the block has already been processed.
        let deltaByteCount = rawUTF8Count - state.processedUTF8Count
        let delta = deltaByteCount > 0
            ? String(decoding: rawCode.utf8.suffix(deltaByteCount), as: UTF8.self)
            : ""
        state.processedUTF8Count = rawUTF8Count

        // No more streaming after this call -- the whole remaining tail becomes one final sealed
        // line, even without a trailing newline, so every line in the block gets exactly one tile.
        let (sealedFromRemaining, finalTail) = Self.splitSealedAndTail(state.tailText + delta)
        var newSealedLines = sealedFromRemaining
        if !finalTail.isEmpty {
            newSealedLines.append(finalTail)
        }
        for line in newSealedLines {
            let (image, size) = Self.rasterizeLine(
                line, colorRuns: nil, font: font, theme: theme, scale: scale, measure: measure
            )
            state.tiles.append(image)
            state.tileHeights.append(size.height)
            state.sealedLineTexts.append(line)
            state.sealedHeight += size.height
            state.maxWidth = max(state.maxWidth, size.width)
            eventObserver?(.sealedLineTileRasterized)
        }
        state.tailText = ""
        state.lastTailImage = nil
        state.lastTailSize = .zero
        state.isDeferred = false

        Self.updateChunks(state, scale: scale)

        let needsAsync = state.coloredLineCount < state.tiles.count
        if needsAsync {
            spawnParse(
                key, state: state, coveredLineCount: state.tiles.count,
                font: font, theme: theme, languageID: languageID,
                highlightRegistry: highlightRegistry, scale: scale, measure: measure,
                eventObserver: eventObserver, onRecolor: onRecolor
            )
        }

        return (state.sealedHeight, CodeBodyLayerContent(
            chunks: state.allChunks,
            tailImage: nil,
            tailSize: .zero,
            sealedSize: CGSize(width: state.maxWidth, height: state.sealedHeight)
        ), needsAsync)
    }

    /// Tears down every hot-stream entry for a key that scrolled out of the working range, was
    /// removed, or just sealed -- mirrors `HotBlockRasterizerStore.evict(_:)`. Cancels any
    /// in-flight parse/recolor-chunk task first so it can never land on a since-recreated entry
    /// for the same key after a remount.
    public func evict(_ keys: Set<BlockKey>) {
        for key in keys {
            entries[key]?.pendingTask?.cancel()
            entries[key]?.pendingDetachedTask?.cancel()
            entries.removeValue(forKey: key)
        }
    }

    /// Declares the current working-range block keys and evicts the least-recently-touched
    /// stranded (outside-window) entries down to `strandedEntryCap`. An entry inside `keys` is
    /// never evicted here, no matter how old -- a still-hot, still-near-viewport block must be
    /// able to reconstruct its split sealed/tail delivery on immediate re-entry, or re-entry
    /// regresses to the single stretched-bitmap fallback the o812 fix removed. Only entries that
    /// scrolled out and were never removed nor sealed are at risk of stranding indefinitely
    /// (VelocityUI-whsy); this bounds that risk without touching still-relevant entries.
    ///
    /// Cheap on the common path (one hot stream, or fewer entries than the cap): a single count
    /// check, no allocation, no window-set work beyond the assignment.
    public func updateWindow(_ keys: Set<BlockKey>) {
        windowKeys = keys
        guard entries.count > strandedEntryCap else { return }
        let stranded = entries.keys.filter { !keys.contains($0) }
        guard stranded.count > strandedEntryCap else { return }
        let victims = stranded
            .sorted { (entries[$0]?.lastTouched ?? 0) < (entries[$1]?.lastTouched ?? 0) }
            .prefix(stranded.count - strandedEntryCap)
        evict(Set(victims))
    }

    /// Drops every entry outside the most recently declared window immediately, regardless of
    /// `strandedEntryCap` -- mirrors `FrozenBitmapStore.handleMemoryPressure()`. An entry inside
    /// the window stays: it's still hot and still near the screen.
    public func handleMemoryPressure() {
        let stranded = entries.keys.filter { !windowKeys.contains($0) }
        evict(Set(stranded))
    }

    /// Whether every sealed line tile for `key` has received its final off-main colorization --
    /// i.e. no more `onRecolor` deliveries are coming from any spawn already in flight. Callers
    /// use this to decide whether an `onRecolor` delivery is safe to treat as authoritative (cache
    /// it under a stable identity, evict the streaming entry) versus one intermediate chunk among
    /// several -- evicting or identity-caching on an intermediate chunk would strand the remaining
    /// lines uncolored. A key with no entry (never streamed, or already evicted) counts as fully
    /// colorized: there is nothing left pending for it.
    func isFullyColorized(_ key: BlockKey) -> Bool {
        guard let state = entries[key] else { return true }
        return state.coloredLineCount >= state.tiles.count
    }
}
#endif
