// RasterRepairSchedulerTests.swift

import XCTest
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class RasterRepairSchedulerTests: XCTestCase {

    /// Hands the test a continuation so it decides when the in-flight job finishes.
    @MainActor private final class GatedJob {
        var continuation: CheckedContinuation<Void, Never>?
        var started = false
        var stale: Set<Int> = []

        func job() -> RasterRepairScheduler.Job {
            { [self] in
                started = true
                await withCheckedContinuation { continuation = $0 }
                return stale
            }
        }

        func waitUntilSuspended() async {
            while continuation == nil { await Task.yield() }
        }

        func finish() {
            continuation?.resume()
            continuation = nil
        }
    }

    private func start(
        _ scheduler: RasterRepairScheduler, _ gated: GatedJob, layouts: Counter,
        prepares: Counter, shouldRetry: @escaping @MainActor (Int) -> Bool = { _ in true }
    ) {
        scheduler.startIfNeeded(
            prepare: { _ in prepares.value += 1; return gated.job() },
            shouldRetry: shouldRetry,
            requestLayout: { layouts.value += 1 }
        )
    }

    @MainActor private final class Counter { var value = 0 }

    func testNothingPendingSpawnsNothing() {
        let scheduler = RasterRepairScheduler()
        let prepares = Counter()
        start(scheduler, GatedJob(), layouts: Counter(), prepares: prepares)
        XCTAssertEqual(scheduler.spawnCount, 0)
        XCTAssertEqual(prepares.value, 0)
        XCTAssertNil(scheduler.task)
    }

    func testRepeatedStartsWhileInFlightSpawnOneJob() async {
        let scheduler = RasterRepairScheduler()
        let gated = GatedJob(), layouts = Counter(), prepares = Counter()
        scheduler.enqueue(1)
        scheduler.enqueue(2)
        start(scheduler, gated, layouts: layouts, prepares: prepares)
        start(scheduler, gated, layouts: layouts, prepares: prepares)
        start(scheduler, gated, layouts: layouts, prepares: prepares)
        XCTAssertEqual(scheduler.spawnCount, 1)
        XCTAssertEqual(prepares.value, 1)

        await gated.waitUntilSuspended()
        let task = scheduler.task
        gated.finish()
        await task?.value
        XCTAssertTrue(scheduler.pendingIndices.isEmpty)
        XCTAssertNil(scheduler.task)
        XCTAssertEqual(layouts.value, 1)
    }

    func testIndicesEnqueuedDuringFlightSurviveTheJob() async {
        let scheduler = RasterRepairScheduler()
        let gated = GatedJob()
        scheduler.enqueue(1)
        start(scheduler, gated, layouts: Counter(), prepares: Counter())
        await gated.waitUntilSuspended()
        scheduler.enqueue(7)
        let task = scheduler.task
        gated.finish()
        await task?.value
        XCTAssertEqual(scheduler.pendingIndices, [7])
    }

    func testCancelClearsInFlightTaskButKeepsPending() async {
        let scheduler = RasterRepairScheduler()
        let gated = GatedJob()
        scheduler.enqueue(4)
        start(scheduler, gated, layouts: Counter(), prepares: Counter())
        await gated.waitUntilSuspended()
        let task = scheduler.task
        scheduler.cancel()
        XCTAssertNil(scheduler.task)
        XCTAssertEqual(scheduler.pendingIndices, [4])
        gated.finish()
        await task?.value
    }

    func testStaleIndicesAreRequeuedAfterRetryDelay() async {
        let scheduler = RasterRepairScheduler()
        let gated = GatedJob(), layouts = Counter()
        gated.stale = [3]
        scheduler.enqueue(3)
        start(scheduler, gated, layouts: layouts, prepares: Counter())
        await gated.waitUntilSuspended()
        let task = scheduler.task
        gated.finish()
        await task?.value
        XCTAssertTrue(scheduler.pendingIndices.isEmpty, "stale index waits out the retry delay")

        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while scheduler.pendingIndices.isEmpty, ContinuousClock.now < deadline { await Task.yield() }
        XCTAssertEqual(scheduler.pendingIndices, [3])
        XCTAssertEqual(layouts.value, 2, "layout is requested after the job and after the retry")
    }

    func testStaleIndexRejectedByShouldRetryIsDropped() async {
        let scheduler = RasterRepairScheduler()
        let gated = GatedJob(), layouts = Counter()
        gated.stale = [3]
        scheduler.enqueue(3)
        start(scheduler, gated, layouts: layouts, prepares: Counter(), shouldRetry: { _ in false })
        await gated.waitUntilSuspended()
        let task = scheduler.task
        gated.finish()
        await task?.value
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while layouts.value < 2, ContinuousClock.now < deadline { await Task.yield() }
        XCTAssertEqual(layouts.value, 2)
        XCTAssertTrue(scheduler.pendingIndices.isEmpty)
    }
}
