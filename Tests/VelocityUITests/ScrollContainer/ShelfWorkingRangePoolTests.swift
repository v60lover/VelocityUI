// ShelfWorkingRangePoolTests.swift

#if canImport(UIKit)
import XCTest
@testable import VelocityUI

@MainActor
final class ShelfWorkingRangePoolTests: XCTestCase {

    private final class FactoryCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func bump() { lock.lock(); n += 1; lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return n }
    }

    private func key(_ id: Int) -> BlockKey { BlockKey(itemID: id, index: 0) }

    private func makePool(capacity: Int, env: RenderEnvironment, counter: FactoryCounter) -> ShelfWorkingRangePool {
        ShelfWorkingRangePool(capacity: capacity) {
            counter.bump()
            return RenderPipeline(
                textPool: env.textPool, layoutCache: env.layoutCache, imageActor: env.imageActor,
                bitmapCache: env.bitmapCache, highlightRegistry: env.highlightRegistry)
        }
    }

    /// 20 cards, width 140, spacing 8.
    private func cardFrames() -> [CGRect] {
        (0..<20).map { CGRect(x: CGFloat($0) * 148, y: 0, width: 140, height: 180) }
    }

    // MARK: - Gate -> pool transitions

    func testOffWindowShelfHasNoRingAndNoPipeline() {
        let counter = FactoryCounter()
        let pool = makePool(capacity: 3, env: RenderEnvironment(), counter: counter)
        let update = pool.updateResidency(windowKeys: [], offsetX: { _ in 0 })
        XCTAssertTrue(update.entered.isEmpty)
        XCTAssertNil(pool.slot(for: key(1)))
        XCTAssertEqual(pool.residentCount, 0)
        XCTAssertEqual(counter.count, 0, "no pipeline is built until a shelf enters the window")
        XCTAssertEqual(pool.residentArtifactCount, 0)
    }

    func testEnterAcquiresAndExitReturnsRing() {
        let counter = FactoryCounter()
        let pool = makePool(capacity: 3, env: RenderEnvironment(), counter: counter)
        var update = pool.updateResidency(windowKeys: [key(1), key(2)], offsetX: { _ in 0 })
        XCTAssertEqual(update.entered.map(\.key), [key(1), key(2)])
        XCTAssertEqual(pool.residentCount, 2)
        XCTAssertEqual(counter.count, 2)
        XCTAssertFalse(pool.slot(for: key(1))!.pipeline === pool.slot(for: key(2))!.pipeline,
                       "each resident shelf owns its own pipeline")

        update = pool.updateResidency(windowKeys: [key(2)], offsetX: { _ in 0 })
        XCTAssertEqual(update.exited, [key(1)])
        XCTAssertNil(pool.slot(for: key(1)))
        XCTAssertEqual(pool.residentCount, 1)
    }

    func testUpdateWithUnchangedWindowDoesNothing() {
        let counter = FactoryCounter()
        let pool = makePool(capacity: 3, env: RenderEnvironment(), counter: counter)
        _ = pool.updateResidency(windowKeys: [key(1)], offsetX: { _ in 0 })
        let slot = pool.slot(for: key(1))
        let update = pool.updateResidency(windowKeys: [key(1)], offsetX: { _ in 0 })
        XCTAssertTrue(update.entered.isEmpty && update.exited.isEmpty && update.denied.isEmpty)
        XCTAssertTrue(pool.slot(for: key(1)) === slot)
        XCTAssertEqual(counter.count, 1)
    }

    // MARK: - Bounds

    func testResidentCountNeverExceedsCapacityAndDeniedShelfEntersAfterAPlaceFrees() {
        let pool = makePool(capacity: 2, env: RenderEnvironment(), counter: FactoryCounter())
        var update = pool.updateResidency(windowKeys: (1...5).map(key), offsetX: { _ in 0 })
        XCTAssertEqual(update.entered.map(\.key), [key(1), key(2)], "most visible shelves win")
        XCTAssertEqual(update.denied, [key(3), key(4), key(5)])
        XCTAssertLessThanOrEqual(pool.residentCount, 2)

        update = pool.updateResidency(windowKeys: [key(2), key(3)], offsetX: { _ in 0 })
        XCTAssertEqual(update.exited, [key(1)])
        XCTAssertEqual(update.entered.map(\.key), [key(3)], "exit frees a place before entries are processed")
        XCTAssertTrue(update.denied.isEmpty)
        XCTAssertEqual(pool.residentCount, 2)
    }

    func testAcquireIsIdempotentAndNilWhenFull() {
        let pool = makePool(capacity: 1, env: RenderEnvironment(), counter: FactoryCounter())
        let a = pool.acquire(for: key(1))
        XCTAssertNotNil(a)
        XCTAssertTrue(pool.acquire(for: key(1)) === a)
        XCTAssertNil(pool.acquire(for: key(2)))
    }

    // MARK: - Offset restore and invalidation

    func testOffsetIsSavedOnReleaseAndRestoredOnReacquire() {
        let pool = makePool(capacity: 2, env: RenderEnvironment(), counter: FactoryCounter())
        _ = pool.acquire(for: key(1))
        pool.release(key(1), offsetX: 321)
        XCTAssertEqual(pool.savedOffsetX(for: key(1)), 321)
        XCTAssertEqual(pool.acquire(for: key(1))?.restoredOffsetX, 321)
        XCTAssertEqual(pool.acquire(for: key(2))?.restoredOffsetX, 0, "offsets do not bleed across shelves")
    }

    func testReleaseInvalidatesRingAndCancelsRepair() {
        let pool = makePool(capacity: 2, env: RenderEnvironment(), counter: FactoryCounter())
        let slot = pool.acquire(for: key(1))!
        slot.workingRange.commit(ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: 100, height: 50)), at: 0)
        slot.repair.enqueue(0)
        pool.release(key(1), offsetX: 0)
        XCTAssertNil(slot.workingRange.entry(at: 0))
        XCTAssertNil(slot.repair.task)
        XCTAssertEqual(slot.warmRange, 0..<0)
        let again = pool.acquire(for: key(1))
        XCTAssertFalse(again === slot, "a re-entering shelf gets a fresh ring")
    }

    // MARK: - Ring advance

    func testRingAdvancesOnlyOnCardBoundaryCrossings() {
        let pool = makePool(capacity: 1, env: RenderEnvironment(), counter: FactoryCounter())
        let slot = pool.acquire(for: key(1))!
        let frames = cardFrames()
        var advances: [ShelfResidencySlot.RingAdvance] = []
        var frameCount = 0
        for x in stride(from: 0.0, through: 700.0, by: 1.0) {
            frameCount += 1
            if let advance = slot.advanceIfCrossed(offsetX: x, viewportWidth: 300, frames: frames, ahead: 1, behind: 0) {
                advances.append(advance)
            }
        }
        // Card i is the leading card while x is in [148(i-1)+140, 148i+140); first report at x=0 is card 0.
        XCTAssertEqual(advances.map(\.leadingCard), [0, 1, 2, 3, 4])
        XCTAssertEqual(slot.advanceCount, 5)
        XCTAssertLessThan(slot.advanceCount, frameCount / 100)
        XCTAssertEqual(advances.first?.warmRange, 0..<4, "visible 0..<3 plus one ahead")
    }

    // MARK: - Budget hook (D14)

    private func commitWarmCards(into slot: ShelfResidencySlot, frames: [CGRect], count: Int) async {
        let tables = (0..<count).map { card in
            flatten(VStackNode { TextNode("Card \(card)") }, itemID: "\(slot.key.itemID)-\(card)")
        }
        _ = slot.advanceIfCrossed(offsetX: 0, viewportWidth: 300, frames: frames, ahead: 1, behind: 0)
        await slot.pipeline.onIndexBoundary(
            warmRange: slot.warmRange, leadingIndex: 0, workingRange: slot.workingRange,
            tables: tables, availableWidth: 140, scale: 2)
        await slot.pipeline.waitForCurrentPrefetch()
    }

    func testResidentShelfCardsAreCountedAndOffWindowShelfIsZero() async {
        let env = RenderEnvironment()
        let feed = FeedScrollView<ChatItem>(environment: env, frame: CGRect(x: 0, y: 0, width: 375, height: 200))
        XCTAssertEqual(feed.rasterArtifactCount(in: 0..<0), 0, "no resident shelf, no inner artifacts")

        let slot = env.shelfPool.acquire(for: key(1))!
        await commitWarmCards(into: slot, frames: cardFrames(), count: 6)
        XCTAssertEqual(slot.warmRange, 0..<4)
        XCTAssertEqual(slot.rasterArtifactCount, 4, "one text raster per warmed card")
        XCTAssertEqual(feed.rasterArtifactCount(in: 0..<0), 4, "the outer count descends into the resident shelf")

        env.shelfPool.release(key(1), offsetX: 0)
        XCTAssertEqual(feed.rasterArtifactCount(in: 0..<0), 0, "a shelf that left the window contributes zero")
    }
}
#endif
