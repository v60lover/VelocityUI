// ShelfController.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

/// Drives ONE shelf's inner scroll: the axis-swapped twin of `FeedScrollView.updateVisibleCells`.
/// `scrollOffsetDidChange(_:)` is synchronous (no await, no Task) and only mounts/recycles card
/// layers; a Task is spawned only when the leading card changes (ring advance) or a raster miss
/// needs repair. Cards use the same two-phase `RenderCell` commit as the outer feed.
///
/// Cards are laid out at one fixed `cardWidth` and the shelf's fixed height, so frames are known
/// from the card count alone. Cell reuse goes through the injected `CellPool`.
@MainActor
final class ShelfController {
    struct Configuration: Sendable, Equatable {
        var cardWidth: CGFloat
        var height: CGFloat
        var spacing: CGFloat = 8
        /// Cards past the visible edge that stay mounted and warm.
        var warmAhead = 4
        var warmBehind = 2
        var snap: ShelfSnap = .continuous
    }

    let slot: ShelfResidencySlot
    let configuration: Configuration
    let environment: RenderEnvironment
    let cellPool: CellPool
    let mediaDispatcher: MediaDispatcher
    /// Parent of every card layer, in content coordinates. Hosted by the surface, or by the outer
    /// cell while the shelf has none (then at `x = -offsetX`).
    let contentLayer = CALayer()

    private(set) var tables: [NodeTable]
    private(set) var frames: [CGRect] = []
    private(set) var visibleCells: [Int: RenderCell] = [:]
    private(set) var offsetX: CGFloat = 0
    private(set) var surface: ShelfScrollSurface?
    private(set) var boundaryTaskSpawnCount = 0
    var viewportWidth: CGFloat
    var displayScale: CGFloat

    var recycleBuffer: [Int] = []
    var scratchKeys: Set<BlockKey> = []
    private var lastOffsetX: CGFloat = 0
    private(set) var isTornDown = false
    var isInteracting = false
    let mediaTracker: MediaVisibilityTracker
    var mediaRefs: [MediaFragmentRef] = []
    var mediaPlacement: ShelfMediaPlacement?
    let hostedViews: HostedViewCoordinator
    /// How much of the shelf the feed shows, 0...1; scales its hosted views' visibility.
    var outerVisibleFraction: CGFloat = 1

    init(
        slot: ShelfResidencySlot,
        tables: [NodeTable],
        configuration: Configuration,
        viewportWidth: CGFloat,
        displayScale: CGFloat,
        environment: RenderEnvironment,
        cellPool: CellPool,
        mediaDispatcher: MediaDispatcher
    ) {
        self.slot = slot
        self.tables = tables
        self.configuration = configuration
        self.viewportWidth = viewportWidth
        self.displayScale = max(1, displayScale)
        self.environment = environment
        self.cellPool = cellPool
        self.mediaDispatcher = mediaDispatcher
        self.mediaTracker = MediaVisibilityTracker(sink: environment.mediaVisibilitySink)
        self.hostedViews = HostedViewCoordinator(store: environment.hostedViews)
        hostedViews.onChange = { [weak self] in self?.syncHostedViews() }
        contentLayer.actions = ["position": NSNull(), "bounds": NSNull(), "sublayers": NSNull()]
        rebuildFrames()
        rebuildMediaRefs()
    }

    /// Convenience for a controller that owns its own pool and dispatcher wiring from `environment`.
    convenience init(
        slot: ShelfResidencySlot,
        tables: [NodeTable],
        configuration: Configuration,
        viewportWidth: CGFloat,
        displayScale: CGFloat,
        environment: RenderEnvironment
    ) {
        self.init(
            slot: slot, tables: tables, configuration: configuration, viewportWidth: viewportWidth,
            displayScale: displayScale, environment: environment,
            cellPool: CellPool(
                placeholderRenderer: environment.placeholderRenderer, videoController: environment.videoController,
                gifPlayback: environment.gifPlayback, liveLayers: environment.liveLayers,
                iconRasters: environment.iconRasters),
            mediaDispatcher: MediaDispatcher(
                imageActor: environment.imageActor, visibleBlockStore: environment.visibleBlockStore,
                bitmapCache: environment.bitmapCache,
                contentDeliveryObserver: environment.contentDeliveryObserver,
                rasterDiagnosticsObserver: environment.rasterDiagnosticsObserver,
                videoPreparation: environment.videoPreparation,
                gifActor: environment.gifActor))
    }

    var contentWidth: CGFloat { frames.last?.maxX ?? 0 }
    var provider: HorizontalLayoutProvider {
        HorizontalLayoutProvider(
            spacing: configuration.spacing, height: configuration.height, cardWidth: configuration.cardWidth)
    }
    /// Width every card is measured at; the same value the pipeline and `LayoutCache` key on.
    var measureWidth: CGFloat { provider.measureWidth(availableWidth: viewportWidth) }

    // MARK: - Scroll path

    /// Synchronous inner scroll entry: no await, no Task. Mounts newly visible cards, recycles
    /// cards outside the warm window, and notifies the pipeline once per card-boundary crossing.
    func scrollOffsetDidChange(_ x: CGFloat) {
        guard !isTornDown else { return }
        offsetX = x
        if surface == nil { contentLayer.frame.origin.x = -x }
        reconcile(refreshKept: false)
    }

    /// Full pass over every visible card, including already-mounted ones: picks up pipeline
    /// commits, repaired bitmaps and a changed card set. Allocates; never call it per frame.
    func refresh() {
        guard !isTornDown else { return }
        reconcile(refreshKept: true)
    }

    private func reconcile(refreshKept: Bool) {
        guard !frames.isEmpty else { return }
        let visible = LayoutAxis.horizontal.visibleIndexRange(
            in: frames, start: offsetX, end: offsetX + viewportWidth)
        let keep = max(0, visible.lowerBound - configuration.warmBehind)
            ..< min(frames.count, visible.upperBound + configuration.warmAhead)

        if let advance = slot.advanceIfCrossed(
            offsetX: offsetX, viewportWidth: viewportWidth, frames: frames,
            ahead: configuration.warmAhead, behind: configuration.warmBehind
        ) {
            spawnBoundary(advance, forward: offsetX >= lastOffsetX)
        }
        lastOffsetX = offsetX

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        recycle(outside: keep)
        for index in visible {
            if let cell = visibleCells[index] {
                if refreshKept { refreshCard(cell, at: index) }
            } else {
                mountCard(at: index)
            }
        }
        syncHostedViews()
        CATransaction.commit()
        reportMedia()
        if !slot.repair.pendingIndices.isEmpty { requestRepairIfNeeded() }
    }

    private func recycle(outside keep: Range<Int>) {
        recycleBuffer.removeAll(keepingCapacity: true)
        for index in visibleCells.keys where !keep.contains(index) { recycleBuffer.append(index) }
        guard !recycleBuffer.isEmpty else { return }
        scratchKeys.removeAll(keepingCapacity: true)
        for index in recycleBuffer where index < tables.count {
            collectFlatBlockKeys(for: tables[index], boxedItemID: tables[index].itemID, into: &scratchKeys)
        }
        if !scratchKeys.isEmpty { environment.visibleBlockStore.demote(scratchKeys, to: environment.bitmapCache) }
        for index in recycleBuffer {
            if let cell = visibleCells.removeValue(forKey: index) {
                cell.layer.removeFromSuperlayer()
                cellPool.returnToPool(cell)
            }
        }
    }

    // MARK: - Boundary

    private func spawnBoundary(_ advance: ShelfResidencySlot.RingAdvance, forward: Bool) {
        boundaryTaskSpawnCount += 1
        environment.pipelineTaskSpawnObserver?()
        let pipeline = slot.pipeline
        let ring = slot.workingRange
        let capturedTables = tables
        let width = measureWidth
        let scale = displayScale
        Task { [weak self] in
            await pipeline.onIndexBoundary(
                warmRange: advance.warmRange, leadingIndex: advance.leadingCard, workingRange: ring,
                tables: capturedTables, availableWidth: width, scale: scale,
                direction: forward ? .down : .up,
                isTableCurrent: { [weak self] index in
                    guard let self, index < self.tables.count, index < capturedTables.count else { return false }
                    return self.tables[index].layoutHash == capturedTables[index].layoutHash
                })
            await pipeline.waitForCurrentPrefetch()
            self?.refresh()
        }
    }

    // MARK: - Cards

    func rebuildFrames() {
        let layout = ResolvedLayout(totalFrame: CGRect(
            x: 0, y: 0, width: measureWidth, height: configuration.height))
        frames = provider.frames(for: Array(repeating: layout, count: tables.count), availableWidth: viewportWidth)
        contentLayer.bounds = CGRect(x: 0, y: 0, width: contentWidth, height: configuration.height)
    }

    private func mountCard(at index: Int) {
        guard index < tables.count else { return }
        let table = tables[index]
        let cell = cellPool.dequeue(kind: .standard)
        cell.displayScale = displayScale
        scratchKeys.removeAll(keepingCapacity: true)
        collectFlatBlockKeys(for: table, boxedItemID: table.itemID, into: &scratchKeys)
        if !scratchKeys.isEmpty { environment.visibleBlockStore.promote(scratchKeys, from: environment.bitmapCache) }
        cell.prepareForReuse(for: table.itemID)
        cell.layer.frame = frames[index]
        if let entry = committedEntry(for: table, at: index) {
            present(entry, in: cell, table: table, index: index, committed: false)
        } else {
            cell.applyLayout([])
            if !tableContainsMedia(table) { cell.suppressPlaceholderForEmptyMount() }
            slot.repair.enqueue(index)
        }
        environment.nodeAnimations.sync(cell: cell, table: table)
        contentLayer.addSublayer(cell.layer)
        visibleCells[index] = cell
    }

    private func refreshCard(_ cell: RenderCell, at index: Int) {
        guard index < tables.count else { return }
        defer { environment.nodeAnimations.sync(cell: cell, table: tables[index]) }
        guard let entry = committedEntry(for: tables[index], at: index) else {
            slot.repair.enqueue(index)
            return
        }
        present(entry, in: cell, table: tables[index], index: index, committed: true)
    }

    /// The ring entry, or a `LayoutCache` hit materialised into the ring (same as the outer feed).
    func committedEntry(for table: NodeTable, at index: Int) -> CellEntry? {
        if let entry = slot.workingRange.entry(at: index) { return entry }
        guard let entry = environment.layoutCache.cachedEntry(
            for: CacheKey(layoutHash: table.layoutHash, width: measureWidth))?.materialized(for: table) else { return nil }
        slot.workingRange.commit(entry.layout, entry.fragments, at: index)
        return entry
    }

    /// Phase 1 (geometry + cache-hit pixels, sync) then fire-and-forget media for what entered.
    /// `committed` keeps old contents until new ones arrive (same-item stale-until-replaced).
    private func present(_ entry: CellEntry, in cell: RenderCell, table: NodeTable, index: Int, committed: Bool) {
        let viewport = CGRect(origin: .zero, size: frames[index].size)
        let result = mediaDispatcher.buildSyncMap(
            for: entry.fragments, table: table, ordinals: table.leafOrdinals(),
            scale: displayScale, viewport: viewport)
        if result.missingRaster { slot.repair.enqueue(index) }
        let entering = committed
            ? cell.updateCommittedBlockViewport(
                fragments: entry.fragments, viewportInCell: viewport,
                synchronousContent: result.map, tiledContent: [:])
            : cell.updateBlockViewport(
                fragments: entry.fragments, viewportInCell: viewport,
                synchronousContent: result.map, tiledContent: [:])
        mediaDispatcher.spawnMediaFetches(
            for: cell, fragments: entering, itemID: table.itemID, scale: displayScale, syncMap: result.map)
    }

    private func tableContainsMedia(_ table: NodeTable) -> Bool {
        table.nodes.contains { node in
            switch node {
            case .image, .gif, .video: return true
            default: return false
            }
        }
    }

    // MARK: - Lifecycle

    /// Replaces the card list (append or update). Mounted cards whose item changed are recycled;
    /// same-item cards keep their contents until the new ones arrive. Ring entries of changed
    /// or removed cards are dropped so repair re-resolves them; an appearance-only change keeps
    /// the entry's layout and re-derives its fragments, so the card repaints in this pass.
    func setTables(_ newTables: [NodeTable]) {
        let oldTables = tables
        tables = newTables
        hostedViews.tablesDidChange()
        for index in 0..<oldTables.count {
            if index >= newTables.count || oldTables[index].layoutHash != newTables[index].layoutHash {
                slot.workingRange.invalidate(at: index)
            } else if oldTables[index].appearanceHash != newTables[index].appearanceHash,
                      let entry = slot.workingRange.entry(at: index) {
                slot.workingRange.commit(
                    entry.layout, extractFragments(table: newTables[index], layout: entry.layout), at: index)
            }
        }
        rebuildFrames()
        rebuildMediaRefs()
        surface?.setContentWidth(contentWidth)
        recycleBuffer.removeAll(keepingCapacity: true)
        for (index, cell) in visibleCells where index >= tables.count || cell.currentItemID != tables[index].itemID {
            recycleBuffer.append(index)
        }
        for index in recycleBuffer {
            if let cell = visibleCells.removeValue(forKey: index) {
                cell.layer.removeFromSuperlayer()
                cellPool.returnToPool(cell)
            }
        }
        refresh()
    }

    /// Returns every card to the pool and stops repair work. The residency slot is released
    /// separately by its pool.
    func teardown() {
        isTornDown = true
        setInteracting(false)
        mediaTracker.unmountAll()
        for cell in visibleCells.values {
            cell.layer.removeFromSuperlayer()
            cellPool.returnToPool(cell)
        }
        visibleCells.removeAll()
        hostedViews.tearDownAll()
        slot.repair.cancel()
        surface?.onScroll = nil
        surface = nil
        contentLayer.removeFromSuperlayer()
    }

    // Internal seam for the surface extension.
    func adopt(surface: ShelfScrollSurface?) { self.surface = surface }
    func setOffset(_ x: CGFloat) { offsetX = x }
}
#endif
