// ShelfControllerTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class ShelfControllerTests: XCTestCase {

    private let shelfKey = BlockKey(itemID: "feed", blockID: BlockID("shelf-A"))
    private let config = ShelfController.Configuration(cardWidth: 140, height: 180, spacing: 8)
    private let viewport: CGFloat = 320

    // MARK: - Fixtures

    private func cardTables(_ count: Int, shelf: BlockKey? = nil) -> [NodeTable] {
        (0..<count).map { card in
            flatten(VStackNode { TextNode("Card \(card)") },
                    itemID: ShelfCardID(shelf: shelf ?? shelfKey, card: card))
        }
    }

    private struct Rig {
        let env: RenderEnvironment
        let slot: ShelfResidencySlot
        let pool: CellPool
        let controller: ShelfController
        let tables: [NodeTable]
    }

    private func makeRig(cards: Int = 30, env: RenderEnvironment? = nil, key: BlockKey? = nil) -> Rig {
        let env = env ?? RenderEnvironment()
        let key = key ?? shelfKey
        let slot = env.shelfPool.acquire(for: key)!
        let pool = CellPool(placeholderRenderer: env.placeholderRenderer)
        let dispatcher = MediaDispatcher(
            imageActor: env.imageActor, visibleBlockStore: env.visibleBlockStore,
            bitmapCache: env.bitmapCache, contentDeliveryObserver: nil, rasterDiagnosticsObserver: nil)
        let tables = cardTables(cards, shelf: key)
        let controller = ShelfController(
            slot: slot, tables: tables, configuration: config, viewportWidth: viewport,
            displayScale: 2, environment: env, cellPool: pool, mediaDispatcher: dispatcher)
        return Rig(env: env, slot: slot, pool: pool, controller: controller, tables: tables)
    }

    /// Commits rings for `range` through the shelf's own pipeline.
    private func warm(_ rig: Rig, _ range: Range<Int>) async {
        await rig.slot.pipeline.onIndexBoundary(
            warmRange: range, leadingIndex: range.lowerBound, workingRange: rig.slot.workingRange,
            tables: rig.tables, availableWidth: 140, scale: 2)
        await rig.slot.pipeline.waitForCurrentPrefetch()
    }

    private func waitUntil(_ message: String, _ condition: () -> Bool) async {
        var spins = 0
        while !condition() && spins < 200_000 { await Task.yield(); spins += 1 }
        XCTAssertTrue(condition(), message)
    }

    private func bruteVisible(_ frames: [CGRect], x: CGFloat) -> Set<Int> {
        Set(frames.indices.filter { frames[$0].maxX > x && frames[$0].minX < x + viewport })
    }

    private func hasContents(_ cell: RenderCell) -> Bool {
        cell.sublayers.values.contains { $0.contents != nil }
    }

    private func allocBlocks(_ body: () -> Void) -> Int {
        var before = malloc_statistics_t(); malloc_zone_statistics(nil, &before)
        body()
        var after = malloc_statistics_t(); malloc_zone_statistics(nil, &after)
        return Int(after.blocks_in_use) - Int(before.blocks_in_use)
    }

    // MARK: - Visible set

    func testMountedCardsCoverBruteForceVisibleSetAtEachOffset() async {
        let rig = makeRig()
        await warm(rig, 0..<30)
        let c = rig.controller
        let maxX = c.contentWidth - viewport
        for x in stride(from: CGFloat(0), through: maxX, by: 37) + [maxX, 0, 500, 123.5] {
            c.scrollOffsetDidChange(x)
            let brute = bruteVisible(c.frames, x: x)
            let mounted = Set(c.visibleCells.keys)
            XCTAssertTrue(brute.isSubset(of: mounted), "offset \(x): visible \(brute) not all mounted (\(mounted))")
            let keepLow = max(0, (brute.min() ?? 0) - c.configuration.warmBehind)
            let keepHigh = min(29, (brute.max() ?? 0) + c.configuration.warmAhead)
            XCTAssertTrue(mounted.allSatisfy { (keepLow...keepHigh).contains($0) }, "offset \(x): stray cards \(mounted)")
            for index in brute {
                let cell = c.visibleCells[index]!
                XCTAssertEqual(cell.layer.frame, c.frames[index])
                XCTAssertTrue(cell.layer.superlayer === c.contentLayer)
            }
        }
    }

    func testFramesUseFixedCardWidthAndShelfHeight() {
        let rig = makeRig(cards: 4)
        XCTAssertEqual(rig.controller.frames.map(\.width), [140, 140, 140, 140])
        XCTAssertEqual(rig.controller.frames.map(\.minX), [0, 148, 296, 444])
        XCTAssertEqual(rig.controller.frames.map(\.height), [180, 180, 180, 180])
        XCTAssertEqual(rig.controller.measureWidth, 140, "cards measure at the card width, not the shelf width")
        XCTAssertEqual(HorizontalLayoutProvider(height: 10).measureWidth(availableWidth: 320), 320)
    }

    func testRealSurfaceDrivesCardsSynchronously() async {
        let rig = makeRig()
        await warm(rig, 0..<30)
        let surface = ShelfScrollSurface()
        rig.controller.attach(surface: surface)
        XCTAssertEqual(surface.contentSize.width, rig.controller.contentWidth)
        XCTAssertTrue(rig.controller.contentLayer.superlayer === surface.layer)

        surface.contentOffset = CGPoint(x: 700, y: 0)
        XCTAssertEqual(rig.controller.offsetX, 700, "delegate fires synchronously from the offset set")
        XCTAssertTrue(bruteVisible(rig.controller.frames, x: 700).isSubset(of: Set(rig.controller.visibleCells.keys)))
        surface.contentOffset = CGPoint(x: 0, y: 0)
        XCTAssertTrue(rig.controller.visibleCells[0] != nil)
        XCTAssertNil(rig.controller.visibleCells[10], "far cards are recycled")
    }

    // MARK: - Task and allocation fences

    func testNoTaskSpawnPerFrameAndBoundaryOnlyAdvance() async {
        let rig = makeRig()
        await warm(rig, 0..<30)
        let c = rig.controller
        var leadings = Set<Int>()
        var frames = 0
        for step in 0..<1_800 {
            let x = CGFloat(step)
            c.scrollOffsetDidChange(x)
            frames += 1
            leadings.insert(LayoutAxis.horizontal.firstIndex(in: c.frames, maxEdgeGreaterThan: x))
        }
        XCTAssertGreaterThan(frames, leadings.count * 10, "many frames per boundary")
        XCTAssertEqual(rig.slot.advanceCount, leadings.count, "ring advances once per card boundary, not per frame")
        XCTAssertEqual(c.boundaryTaskSpawnCount, rig.slot.advanceCount, "one Task per advance")
        XCTAssertEqual(rig.slot.repair.spawnCount, 0, "no repair Task spawned by scrolling alone")
    }

    func testRepositionPathAllocatesNothingWithinAStableWindow() async {
        let rig = makeRig()
        await warm(rig, 0..<30)
        let c = rig.controller
        let surface = ShelfScrollSurface()
        c.attach(surface: surface)
        for x in 0..<400 { c.scrollOffsetDidChange(CGFloat(x)) }
        c.scrollOffsetDidChange(300)
        let spawns = c.boundaryTaskSpawnCount

        // 300...330: same visible set, same leading card, so nothing mounts, recycles or advances.
        let direct = allocBlocks { for i in 0..<10_000 { c.scrollOffsetDidChange(300 + CGFloat(i % 30)) } }
        let baseline = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        baseline.contentSize = surface.contentSize
        for i in 0..<300 { baseline.contentOffset.x = CGFloat(i) }
        let bare = allocBlocks { for i in 0..<2_000 { baseline.contentOffset.x = 300 + CGFloat(i % 30) } }
        let viaSurface = allocBlocks { for i in 0..<2_000 { surface.contentOffset.x = 300 + CGFloat(i % 30) } }
        print("[ShelfController] alloc blocks: direct10k=\(direct) surface2k=\(viaSurface) bare2k=\(bare)")

        XCTAssertLessThanOrEqual(direct, 200, "reposition must not allocate per call")
        XCTAssertLessThanOrEqual(viaSurface - bare, 200, "the controller adds no per-frame allocation over a bare UIScrollView")
        XCTAssertEqual(c.boundaryTaskSpawnCount, spawns, "no Task inside the stable window")

        var sink: [[Int]] = []
        let control = allocBlocks { for i in 0..<2_000 { sink.append([i]) } }
        XCTAssertGreaterThan(control, 1_000, "the fence must see an allocating body")
        XCTAssertEqual(sink.count, 2_000)
    }

    // MARK: - Recycling

    func testRecycleReturnsLayersToInjectedPool() async {
        let rig = makeRig()
        await warm(rig, 0..<30)
        let c = rig.controller
        for x in stride(from: CGFloat(0), through: c.contentWidth - viewport, by: 11) { c.scrollOffsetDidChange(x) }
        XCTAssertGreaterThan(rig.pool.returnToPoolCount, 20, "scrolling 30 cards recycles through the injected pool")
        XCTAssertGreaterThan(rig.pool.dequeueHitCount, rig.pool.dequeueAllocCount, "later mounts are served by the pool")
        XCTAssertLessThanOrEqual(rig.pool.dequeueAllocCount, 10, "live cells stay bounded by the keep window")
        let before = rig.pool.returnToPoolCount
        let mounted = c.visibleCells.count
        c.teardown()
        XCTAssertEqual(rig.pool.returnToPoolCount - before, mounted, "teardown returns every mounted card")
        XCTAssertTrue(c.visibleCells.isEmpty)
    }

    // MARK: - Two-phase commit

    func testGeometryIsImmediateAndContentArrivesAfterPipelineCommit() async {
        let rig = makeRig()
        let c = rig.controller
        c.scrollOffsetDidChange(0)
        let cell = c.visibleCells[0]!
        XCTAssertEqual(cell.layer.frame, c.frames[0], "phase 1: geometry is synchronous")
        XCTAssertFalse(hasContents(cell), "no content before the pipeline commits")
        XCTAssertNil(rig.slot.workingRange.entry(at: 0))

        await waitUntil("pipeline commits the first card") { rig.slot.workingRange.entry(at: 0) != nil }
        await rig.slot.pipeline.waitForCurrentPrefetch()
        c.refresh()
        XCTAssertTrue(hasContents(c.visibleCells[0]!), "phase 2: content lands after the commit")
    }

    func testSameItemKeepsOldContentsUntilReplaced() async throws {
        let rig = makeRig()
        await warm(rig, 0..<30)
        let c = rig.controller
        c.scrollOffsetDidChange(0)
        let cell = try XCTUnwrap(c.visibleCells[0])
        let old = try XCTUnwrap(cell.sublayers.values.compactMap { $0.contents }.first) as! CGImage

        // Same item, bitmap gone from both stores: the mounted layer keeps its old pixels.
        var keys = Set<BlockKey>()
        collectFlatBlockKeys(for: rig.tables[0], boxedItemID: rig.tables[0].itemID, into: &keys)
        rig.env.visibleBlockStore.evict(keys)
        rig.env.bitmapCache.evict(keys)
        c.refresh()
        let kept = cell.sublayers.values.compactMap { $0.contents }.first.map { $0 as! CGImage }
        XCTAssertTrue(kept === old, "same-item refresh keeps stale contents until new ones arrive")
        XCTAssertEqual(rig.slot.repair.pendingIndices, [0], "the miss is enqueued for repair")
    }

    // MARK: - Raster repair

    func testEvictedInnerCardIsDetectedAndRepairedWithoutSyncRasterization() async throws {
        let rig = makeRig()
        await warm(rig, 0..<30)
        let c = rig.controller
        c.scrollOffsetDidChange(0)
        var keys = Set<BlockKey>()
        for i in 0..<3 { collectFlatBlockKeys(for: rig.tables[i], boxedItemID: rig.tables[i].itemID, into: &keys) }
        c.scrollOffsetDidChange(2_000)
        rig.env.visibleBlockStore.evict(keys)
        rig.env.bitmapCache.evict(keys)
        let bytes = rig.env.visibleBlockStore.currentByteTotal + rig.env.bitmapCache.currentByteTotal

        c.scrollOffsetDidChange(0)
        for _ in 0..<50 { c.scrollOffsetDidChange(0) }
        XCTAssertTrue(rig.slot.repair.pendingIndices.isSuperset(of: [0, 1]), "visible evicted cards are queued")
        XCTAssertEqual(rig.slot.repair.spawnCount, 1, "repeated frames coalesce into one repair job")
        XCTAssertEqual(rig.env.visibleBlockStore.currentByteTotal + rig.env.bitmapCache.currentByteTotal, bytes,
                       "the sync path rasterized nothing")

        await waitUntil("repair finishes") { rig.slot.repair.task == nil && rig.slot.repair.pendingIndices.isEmpty }
        c.refresh()
        for i in 0..<2 { XCTAssertTrue(hasContents(try XCTUnwrap(c.visibleCells[i])), "card \(i) repainted") }
    }

    // MARK: - Offset save / restore

    func testOffsetSurvivesSurfaceReleaseAndReacquire() async {
        let env = RenderEnvironment(shelfSurfacePoolCapacity: 1)
        let rig = makeRig(env: env)
        await warm(rig, 0..<30)
        let c = rig.controller
        let lease = env.shelfSurfacePool.acquire(for: shelfKey, visibleFraction: 1)!
        c.attach(surface: lease.surface)
        lease.surface.setOffsetX(310)
        XCTAssertEqual(c.offsetX, 310)

        c.detachSurface()
        env.shelfSurfacePool.release(shelfKey)
        XCTAssertEqual(env.shelfPool.savedOffsetX(for: shelfKey), 310)
        XCTAssertNil(c.surface)
        XCTAssertEqual(c.contentLayer.frame.origin.x, -310, "undraggable shelf still shows its cards at the saved offset")

        let again = env.shelfSurfacePool.acquire(for: shelfKey, visibleFraction: 1)!
        c.attach(surface: again.surface)
        XCTAssertEqual(again.surface.contentOffset.x, 310, "restored on re-acquire")
        XCTAssertEqual(c.offsetX, 310)
        XCTAssertTrue(bruteVisible(c.frames, x: 310).isSubset(of: Set(c.visibleCells.keys)))
    }

    func testPoolEvictionOffsetIsRecordedThroughSurfaceWasReclaimed() async {
        let env = RenderEnvironment(shelfSurfacePoolCapacity: 1)
        let keyB = BlockKey(itemID: "feed", blockID: BlockID("shelf-B"))
        let a = makeRig(env: env)
        let b = makeRig(env: env, key: keyB)
        let leaseA = env.shelfSurfacePool.acquire(for: shelfKey, visibleFraction: 0.2)!
        a.controller.attach(surface: leaseA.surface)
        leaseA.surface.setOffsetX(450)

        let leaseB = env.shelfSurfacePool.acquire(for: keyB, visibleFraction: 0.9)!
        let evicted = try? XCTUnwrap(leaseB.evicted)
        XCTAssertEqual(evicted?.key, shelfKey)
        a.controller.surfaceWasReclaimed(offsetX: evicted!.offsetX)
        b.controller.attach(surface: leaseB.surface)

        XCTAssertEqual(env.shelfPool.savedOffsetX(for: shelfKey), 450)
        XCTAssertNil(a.controller.surface)
        XCTAssertEqual(a.controller.offsetX, 450)
        XCTAssertEqual(b.controller.offsetX, 0, "no offset bleeds between shelves on a reused surface")
    }

    // MARK: - Cards list changes and keys

    func testAppendGrowsContentAndKeepsMountedCards() async {
        let rig = makeRig(cards: 10)
        let c = rig.controller
        let surface = ShelfScrollSurface()
        c.attach(surface: surface)
        c.scrollOffsetDidChange(0)
        let mounted = c.visibleCells
        let widthBefore = c.contentWidth
        c.setTables(cardTables(15))
        XCTAssertEqual(c.contentWidth, widthBefore + 5 * 148)
        XCTAssertEqual(surface.contentSize.width, c.contentWidth)
        for (index, cell) in mounted { XCTAssertTrue(c.visibleCells[index] === cell, "card \(index) kept its layer") }
    }

    func testChangedCardContentAtSameIndexKeepsOldPixelsThenShowsNew() async throws {
        let rig = makeRig(cards: 10)
        await warm(rig, 0..<10)
        let c = rig.controller
        c.scrollOffsetDidChange(0)
        c.refresh()
        let cell = try XCTUnwrap(c.visibleCells[0])
        let oldPixels = cell.sublayers.values.compactMap(\.contents).map { $0 as AnyObject }
        XCTAssertFalse(oldPixels.isEmpty, "precondition: card 0 painted")

        var next = cardTables(10)
        next[0] = flatten(VStackNode { TextNode("Edited card") }, itemID: ShelfCardID(shelf: shelfKey, card: 0))
        XCTAssertNotEqual(next[0].layoutHash, rig.tables[0].layoutHash)
        c.setTables(next)

        XCTAssertNil(rig.slot.workingRange.entry(at: 0), "stale ring entry dropped")
        XCTAssertNotNil(rig.slot.workingRange.entry(at: 1), "other slots survive")
        XCTAssertTrue(c.visibleCells[0] === cell, "same layer kept")
        XCTAssertTrue(hasContents(cell), "old bitmap stays until the new raster lands")

        await waitUntil("new content landed") {
            let fresh = cell.sublayers.values.compactMap(\.contents).map { $0 as AnyObject }
            return rig.slot.workingRange.entry(at: 0) != nil
                && !fresh.isEmpty && !fresh.contains { f in oldPixels.contains { $0 === f } }
        }
    }

    func testCardKeysAreScopedByShelf() {
        let other = BlockKey(itemID: "feed", blockID: BlockID("shelf-B"))
        var a = Set<BlockKey>(), b = Set<BlockKey>()
        collectFlatBlockKeys(for: cardTables(1)[0], boxedItemID: cardTables(1)[0].itemID, into: &a)
        collectFlatBlockKeys(for: cardTables(1, shelf: other)[0], boxedItemID: cardTables(1, shelf: other)[0].itemID, into: &b)
        XCTAssertFalse(a.isEmpty)
        XCTAssertTrue(a.isDisjoint(with: b), "the same card id in two shelves never shares a key")
    }
}
#endif
