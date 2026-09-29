// StreamingDeliveryCoordinator.swift

#if canImport(UIKit)
import UIKit

/// Stores a sealed tall code body as tiles and returns the tile content to mount in its place.
typealias CodeBodySealHandler = @MainActor (Int, BlockKey, CodeBodyRasterIdentity, CodeBodyLayerContent) -> CodeBodyLayerContent

/// Owns per-feed streaming document revisions and, as dependent beads land, the measurement
/// and raster scheduling `FeedScrollView` used to perform inline (VelocityUI-ln1g.5).
///
/// `@MainActor final class`, not `Sendable` -- same shape as `HotTableRasterizerStore` and
/// `HotBlockRasterizerStore`: touched only from `FeedScrollView`'s synchronous MainActor path.
///
/// Does not store a `RenderEnvironment` -- `RenderEnvironment` owns this coordinator via
/// `let streamingDeliveryCoordinator`, so holding one back would be a retain cycle. Methods that
/// need collaborators (raster stores, caches, observers) take `environment` as a parameter.
@MainActor
public final class StreamingDeliveryCoordinator {
    private var revisions: [AnyHashable: UInt64] = [:]

    public init() {}

    /// Records the latest known document revision for an item. Pure observation for now --
    /// dependent beads will use this to decide what to schedule and what to reject as stale.
    public func noteDocumentRevision<ID: Hashable & Sendable>(itemID: ID, revision: UInt64) {
        revisions[AnyHashable(itemID)] = revision
    }

    /// Clears every tracked revision. Call this alongside `FeedScrollView.documentRevisions`'s own
    /// reset on a configuration change (e.g. Dynamic Type) -- both are the same logical state split
    /// across two owners, and a change that invalidates one invalidates the other.
    public func resetRevisions() {
        revisions.removeAll(keepingCapacity: true)
    }

    /// Relocated from `FeedScrollView.applyRetainedHotTableTail` (VelocityUI-ln1g.5.2) --
    /// behavior, guards, and call sites are unchanged, only the host type moved.
    func applyRetainedHotTableTail<ID: Hashable & Sendable>(
        environment: RenderEnvironment,
        previousTable: NodeTable, previousFragments: [Fragment],
        newTable: NodeTable, itemID: ID, changedStart: Int,
        width: CGFloat, scale: CGFloat,
        onDelivery: @MainActor @escaping (HotTableRenderResult, Bool) -> Void
    ) -> (height: CGFloat, fragments: [Fragment], textBitmaps: [Int: CGImage], codeBodyContents: [Int: CodeBodyLayerContent])? {
        guard previousTable.nodes.count == newTable.nodes.count,
              newTable.nodes.count > 1,
              changedStart == newTable.nodes.count - 2,
              case .vstack = previousTable.nodes[0], case .vstack = newTable.nodes[0],
              previousTable.children(of: 0).count == previousTable.nodes.count - 1,
              newTable.children(of: 0).count == newTable.nodes.count - 1 else { return nil }

        let nodeIndex = newTable.nodes.count - 1
        guard case .table = previousTable.nodes[nodeIndex],
              case .table(let descriptor) = newTable.nodes[nodeIndex],
              newTable.blockLifecycle(at: nodeIndex) == .hot,
              previousTable.blockID(at: nodeIndex) == newTable.blockID(at: nodeIndex),
              let prior = previousFragments.last, prior.id == nodeIndex,
              let contract = newTable.blockRenderContract(
                  at: nodeIndex, itemID: itemID, logicalOrdinal: nodeIndex - 1
              ) else { return nil }

        environment.hotTableRasterizerStore.submit(
            HotTableRenderSnapshot(
                key: contract.key, generation: 0, descriptor: descriptor,
                width: width, scale: scale, isFinal: false
            ),
            renderer: { [formulaCache = environment.formulaCache, fontProvider = environment.mathFontProvider] snapshot, state in
                rasterizeHotTable(snapshot, state: state, formulaCache: formulaCache, fontProvider: fontProvider)
            },
            onDelivery: onDelivery,
            observer: environment.rasterDiagnosticsObserver
        )
        return (prior.frame.maxY, previousFragments, [:], [:])
    }

    /// Relocated from `FeedScrollView.applyRetainedHotTextTail` (VelocityUI-ln1g.5.2) --
    /// behavior, guards, and call sites are unchanged, only the host type moved.
    func applyRetainedHotTextTail<ID: Hashable & Sendable>(
        environment: RenderEnvironment,
        previousTable: NodeTable, previousFragments: [Fragment],
        newTable: NodeTable, itemID: ID, changedStart: Int,
        width: CGFloat, scale: CGFloat
    ) -> (height: CGFloat, fragments: [Fragment], textBitmaps: [Int: CGImage], codeBodyContents: [Int: CodeBodyLayerContent])? {
        guard environment.hotBlockRasterizeEnabled,
              previousTable.nodes.count == newTable.nodes.count,
              newTable.nodes.count > 1,
              changedStart == newTable.nodes.count - 2,
              case .vstack = previousTable.nodes[0], case .vstack = newTable.nodes[0],
              previousTable.children(of: 0).count == previousTable.nodes.count - 1,
              newTable.children(of: 0).count == newTable.nodes.count - 1,
              !newTable.frame(at: 0).isSpecified else { return nil }

        let nodeIndex = newTable.nodes.count - 1
        guard case .text = previousTable.nodes[nodeIndex],
              case .text(let descriptor) = newTable.nodes[nodeIndex],
              descriptor.codeBlockRole == nil,
              newTable.blockLifecycle(at: nodeIndex) == .hot,
              previousTable.blockID(at: nodeIndex) == newTable.blockID(at: nodeIndex),
              !newTable.frame(at: nodeIndex).isSpecified,
              let prior = previousFragments.last,
              prior.id == nodeIndex,
              let contract = newTable.blockRenderContract(
                  at: nodeIndex, itemID: itemID, logicalOrdinal: nodeIndex - 1
              ) else { return nil }

        let block = Block(
            contract: contract, id: nodeIndex,
            frame: CGRect(x: 0, y: 0, width: width, height: 0)
        )
        let result = environment.hotBlockRasterizerStore.append(
            descriptor, width: width, scale: scale, contentHash: block.contentHash,
            for: block.key, formulaCache: environment.formulaCache,
            fontProvider: environment.mathFontProvider,
            observer: environment.rasterDiagnosticsObserver
        )
        // Hot text stays in the rasterizer's tiles (not VisibleBlockStore) until it seals --
        // storing a full-height image per token is exactly the O(block) cost tiles remove.
        let frameWidth = result.content?.totalSize.width ?? width
        let frame = CGRect(
            x: prior.frame.minX, y: prior.frame.minY,
            width: frameWidth, height: result.height
        )
        var fragments = previousFragments
        fragments[fragments.count - 1] = Fragment(
            id: nodeIndex, blockID: block.blockID, content: .text(descriptor), frame: frame
        )
        let height = prior.frame.minY + result.height
        let tiles = result.content.map { [nodeIndex: $0] } ?? [:]
        return (height, fragments, [:], tiles)
    }

    /// Relocated from `FeedScrollView.applyInPlaceBlockDiff`'s local `submitHotTable`
    /// (VelocityUI-ln1g.5.3.1) -- behavior and guard unchanged, only the host type moved.
    func submitHotTable(
        environment: RenderEnvironment,
        newTable: NodeTable, block: Block, scale: CGFloat, isFinal: Bool,
        onDelivery: @MainActor @escaping (HotTableRenderResult, Bool) -> Void
    ) -> Bool {
        guard case .table(let descriptor) = newTable.nodes[block.fragment.id] else { return false }
        environment.hotTableRasterizerStore.submit(
            HotTableRenderSnapshot(
                key: block.key, generation: 0, descriptor: descriptor, width: block.width,
                scale: scale, isFinal: isFinal
            ),
            renderer: { [formulaCache = environment.formulaCache, fontProvider = environment.mathFontProvider] snapshot, state in
                rasterizeHotTable(snapshot, state: state, formulaCache: formulaCache, fontProvider: fontProvider)
            },
            onDelivery: onDelivery,
            observer: environment.rasterDiagnosticsObserver
        )
        return true
    }

    /// Relocated from `FeedScrollView.applyInPlaceBlockDiff`'s local `measureAndRasterizeMathBlock`
    /// (VelocityUI-ln1g.5.3.2) -- behavior unchanged, only the host type moved. `measure` crosses
    /// the FeedScrollView<->coordinator boundary as a closure (mirroring `onDelivery` elsewhere)
    /// because the real measure helper on the FeedScrollView side increments a `_testHooks`
    /// counter this type must not know about.
    func measureAndRasterizeMathBlock(
        environment: RenderEnvironment,
        newTable: NodeTable, block: Block, scale: CGFloat,
        measure: (TextDescriptor, CGFloat) -> CGSize
    ) -> (height: CGFloat, size: CGSize, bitmap: CGImage?)? {
        guard case .mathBlock = block.fragment.content,
              case .mathBlock(let d) = newTable.nodes[block.fragment.id] else { return nil }
        let mathLayout = layoutMathBlock(
            rawTeX: d.rawTeX, font: d.font, color: d.color, width: block.width,
            cache: environment.formulaCache,
            allowFormula: d.lifecycle != .hot,
            measure: measure)
        // Must match LayoutEngine's `.mathBlock` contentSize computation exactly (Section 3
        // cross-site consistency) so the sync and async paths can never disagree.
        let size: CGSize
        switch mathLayout {
        case .formula(_, _, let m): size = CGSize(width: max(m.width, block.width), height: m.height)
        case .literal(_, let s):    size = s
        }
        let raster = rasterizeMathBlock(mathLayout, blockWidth: block.width,
                                        scale: scale, fontProvider: environment.mathFontProvider)
        // Persist into the resident tier under `block.key` -- exactly what the text helpers do.
        // Without this the raster lives only in this round's `textBitmaps`; on the next token
        // the now-sealed block is `.reused` (not re-measured), and `buildSyncMap`'s resident
        // lookup finds nothing -- the formula blanks until the whole message stops streaming.
        if let bitmap = raster.image {
            environment.visibleBlockStore.store(bitmap, size: size, for: block.key)
        }
        return (size.height, size, raster.image)
    }

    /// Relocated from `FeedScrollView.applyInPlaceBlockDiff`'s local `measureAndRasterizeHot`
    /// (VelocityUI-ln1g.5.3.3) -- behavior unchanged, only the host type moved. Generic over `ID`
    /// because `codeBodyKey` needs `itemID` to build a `BlockKey`, same as
    /// `applyRetainedHotTableTail`/`applyRetainedHotTextTail`.
    ///
    /// `codeBodyContent` carries a code body's chunks or a hot paragraph's tiles -- the caller's
    /// `codeBodyContents` accumulator is per-diff-call local state owned by `FeedScrollView`, not this coordinator, so
    /// it can't move here; the caller writes it in when this returns non-nil.
    /// `_testHooks.blockDiffHotAppendCallCount` likewise stays a FeedScrollView-side concern -- the
    /// caller bumps it before delegating.
    func measureAndRasterizeHot<ID: Hashable & Sendable>(
        environment: RenderEnvironment,
        itemID: ID, block: Block, themeSnapshot: HighlightThemeSnapshot, scale: CGFloat,
        measure: @escaping (TextDescriptor, CGFloat) -> CGSize,
        codeStreamDelivery: @MainActor @escaping (Int, CodeBodyLayerContent) -> Void
    ) -> (height: CGFloat, bitmap: CGImage?, codeBodyContent: CodeBodyLayerContent?)? {
        guard case .text(let descriptor) = block.fragment.content else { return nil }
        if case .body(let chrome) = descriptor.codeBlockRole {
            let fragmentID = block.fragment.id
            let bodyKey = BlockKey(
                itemID: itemID,
                blockID: codePartID(owner: block.blockID, nodeIndex: block.fragment.id, part: .codeBody)
            )
            let result = environment.hotCodeStreamStore.append(
                bodyKey,
                rawCode: descriptor.content,
                font: descriptor.font,
                theme: themeSnapshot.theme,
                themeGeneration: themeSnapshot.generation,
                languageID: LanguageID(fenceInfo: chrome.language),
                highlightRegistry: environment.highlightRegistry,
                scale: scale,
                measure: measure,
                eventObserver: environment.codeStreamObserver,
                onRecolor: { content in codeStreamDelivery(fragmentID, content) }
            )
            return (result.height, nil, result.content)
        }
        let result = environment.hotBlockRasterizerStore.append(
            descriptor, width: block.width, scale: scale, contentHash: block.contentHash, for: block.key,
            formulaCache: environment.formulaCache, fontProvider: environment.mathFontProvider,
            observer: environment.rasterDiagnosticsObserver
        )
        // Tiles travel through `codeBodyContent`, same transport as a code body's chunks.
        return (result.height, nil, result.content)
    }

    /// Relocated from `FeedScrollView.applyInPlaceBlockDiff`'s local `measureAndMaybeFreeze`
    /// (VelocityUI-ln1g.5.3.4) -- behavior unchanged, only the host type moved. Generic over `ID`
    /// for the same `codeBodyKey` reason as `measureAndRasterizeHot`.
    ///
    /// `measure`/`rasterize` cross as closure parameters because the real helpers on the
    /// FeedScrollView side bump `_testHooks.blockDiffMeasureCallCount`/
    /// `blockDiffRasterizeCallCount`; `freeze(_:)` is always called with a fresh, empty `cache`
    /// here (mirroring the original), so its short-circuit branch never hits and both closures
    /// fire exactly once whenever the plain-text branch below runs -- the caller's closures can
    /// bump their counters unconditionally inside themselves, no extra signal needs to cross back.
    ///
    /// `codeBodyContent` is non-nil only on the code-body branch, same reporting-back shape as
    /// `measureAndRasterizeHot`.
    func measureAndMaybeFreeze<ID: Hashable & Sendable>(
        environment: RenderEnvironment,
        itemID: ID, block: Block, themeSnapshot: HighlightThemeSnapshot,
        codeBodyIdentity: CodeBodyRasterIdentity, scale: CGFloat,
        measure: @escaping TextMeasure,
        rasterize: @escaping TextRasterize,
        codeStreamDelivery: @MainActor @escaping (Int, CodeBodyLayerContent) -> Void,
        sealTallCode: CodeBodySealHandler? = nil
    ) -> (height: CGFloat, bitmap: CGImage?, codeBodyContent: CodeBodyLayerContent?)? {
        guard case .text(let descriptor) = block.fragment.content else { return nil }
        // On seal, reuse the composited bitmap the hot-append path already produced instead
        // of a fresh measure/rasterize. catchUpAndFinalize first re-appends the descriptor's
        // current content so a block that grew further this round is caught up before the
        // seal check. Always tears down the entry so a stale hot rasterizer never lingers.
        if let sealed = environment.hotBlockRasterizerStore.catchUpAndSeal(
            block.key, descriptor: descriptor, width: block.width, scale: scale, contentHash: block.contentHash,
            formulaCache: environment.formulaCache, fontProvider: environment.mathFontProvider
        ) {
            environment.storeSealed(sealed, for: block.key)
            switch sealed {
            case .bitmap(let size, let image): return (size.height, image, nil)
            case .tiles(let tiles): return (tiles.grid.blockHeight, nil, tiles.content)
            }
        }
        // A code block body that was never hot in this session (e.g. loaded already-sealed
        // from history) never touched HotBlockRasterizerStore above -- it needs the real
        // syntax-highlighted, non-wrapping raster, not the generic freeze() path below (which
        // would rasterize the plain, container-clipped TextDescriptor Flattener produced).
        //
        // `finalize` folds any still-open tail into a final sealed line and spawns at most one
        // off-main parse for whatever isn't colorized yet -- it never runs tree-sitter or a
        // whole-block rasterization inline, so a large block never hitches this scroll-adjacent
        // seal path. The synchronous return may still contain plain (uncolored) tiles; the
        // fully-colorized composite lands later via `onRecolor`, which persists it into
        // `visibleBlockStore` under the same identity and pushes it to the live cell, then frees
        // the per-line streaming state -- eviction only happens here immediately when no async
        // colorization is pending.
        if case .body(let chrome) = descriptor.codeBlockRole {
            let bodyKey = BlockKey(
                itemID: itemID,
                blockID: codePartID(owner: block.blockID, nodeIndex: block.fragment.id, part: .codeBody)
            )
            let fragmentID = block.fragment.id
            let hotCodeStreamStore = environment.hotCodeStreamStore
            let visibleBlockStore = environment.visibleBlockStore
            let result = hotCodeStreamStore.finalize(
                bodyKey,
                rawCode: descriptor.content,
                font: descriptor.font,
                theme: themeSnapshot.theme,
                themeGeneration: themeSnapshot.generation,
                languageID: LanguageID(fenceInfo: chrome.language),
                highlightRegistry: environment.highlightRegistry,
                scale: scale,
                measure: measure,
                eventObserver: environment.codeStreamObserver,
                onRecolor: { content in
                    // `finalize`'s colorization can land across several bounded chunks (see
                    // `HotCodeStreamStore.recolorChunkSize`) -- evicting or stamping the
                    // stable `codeBodyIdentity` on anything but the LAST chunk would strand
                    // the remaining lines uncolored (a later chunk's `deliverColorRuns` would
                    // find its entry gone and silently drop) and let a still-partially-plain
                    // bitmap be cached as if it were the identity's final, authoritative
                    // raster. `isFullyColorized` is checked fresh on every delivery so only
                    // the chunk that actually completes colorization treats itself as final.
                    let isFinal = hotCodeStreamStore.isFullyColorized(bodyKey)
                    // A tall body is handed over as bounded tiles, never one composed bitmap.
                    if isFinal, let sealTallCode, TextTileGrid(blockHeight: content.totalSize.height, scale: scale) != nil {
                        codeStreamDelivery(fragmentID, sealTallCode(fragmentID, bodyKey, codeBodyIdentity, content))
                        hotCodeStreamStore.evict([bodyKey])
                        return
                    }
                    // Only flatten+persist on the delivery that actually finishes colorization.
                    // `composeFullImage` is O(sealed height) -- fine once per block, but calling
                    // it on every intermediate chunked delivery would reintroduce exactly the
                    // O(sealedHeight)-per-turn cost this bead removes from the recolor path.
                    if isFinal, let composed = HotCodeStreamStore.composeFullImage(content, scale: scale) {
                        visibleBlockStore.store(composed.image, size: composed.size, for: bodyKey, codeBodyIdentity: codeBodyIdentity)
                    }
                    codeStreamDelivery(fragmentID, content)
                    if isFinal {
                        hotCodeStreamStore.evict([bodyKey])
                    }
                }
            )
            if let sealTallCode, TextTileGrid(blockHeight: result.content.totalSize.height, scale: scale) != nil {
                // Still-plain lines keep painting from chunks until the recolor seals them as tiles.
                guard !result.needsAsyncColorization else { return (result.height, nil, result.content) }
                let tiled = sealTallCode(fragmentID, bodyKey, codeBodyIdentity, result.content)
                hotCodeStreamStore.evict([bodyKey])
                return (result.height, nil, tiled)
            }
            // Runs once per `finalize()` call (fence close), not per line -- an O(sealed
            // height) one-shot flatten here is fine, unlike on the hot append path.
            guard let composed = HotCodeStreamStore.composeFullImage(result.content, scale: scale) else {
                return (result.height, nil, result.content)
            }
            // Only stamp the stable `codeBodyIdentity` when this synchronous result is
            // already fully colorized -- a plain/partially-colored bitmap stored under the
            // same identity as the eventual colorized one would let a scroll-out demote (see
            // `FeedScrollView+Scroll.swift`) freeze it into the cache as a permanently "valid"
            // hit for that identity, even though colorization never finished (the async
            // delivery is dropped once the entry is evicted underneath it).
            visibleBlockStore.store(
                composed.image, size: composed.size, for: bodyKey,
                codeBodyIdentity: result.needsAsyncColorization ? nil : codeBodyIdentity
            )
            if !result.needsAsyncColorization {
                hotCodeStreamStore.evict([bodyKey])
            }
            return (result.height, composed.image, result.content)
        }
        var localCache: [BlockKey: FreezeState] = [:]
        // `freeze(_:)` always measures before rasterizing, but on a rasterize failure
        // (degenerate size, e.g. a still-empty just-appended block) returns bare `.hot` with
        // no size. Capture the measured size via the injected `measure` closure so the `.hot`
        // fallback below can reuse it — a second measure call there would double-count this
        // block's cost for the same update.
        var measuredSize: CGSize?
        let state = freeze(
            block, scale: scale, cache: &localCache,
            measure: { descriptor, w in
                let s = measure(descriptor, w)
                measuredSize = s
                return s
            },
            rasterize: rasterize
        )
        switch state {
        case .frozen(let size, let bitmap):
            environment.visibleBlockStore.store(bitmap, size: size, for: block.key)
            return (size.height, bitmap, nil)
        case .hot:
            // Rasterization failed on a degenerate size — freeze() intentionally returns
            // uncached .hot so a later call can retry; `measuredSize` was already captured
            // above. No bitmap: RenderCell paints blank instead of a stale/wrong image for
            // this fragment id until a later round rasterizes successfully.
            return (measuredSize?.height ?? 0, nil, nil)
        }
    }
}
#endif
