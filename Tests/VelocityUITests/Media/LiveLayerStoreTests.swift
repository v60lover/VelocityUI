// LiveLayerStoreTests.swift

import XCTest
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class LiveLayerStoreTests: XCTestCase {

    private func key(_ item: String) -> BlockKey { BlockKey(itemID: item, index: 2) }

    func testFirstSightOnlyRecordsTheBaseline() {
        let store = LiveLayerStore()
        XCTAssertFalse(store.shouldPlayOnce(key("post5"), trigger: 3), "first appearance must not play")
        XCTAssertFalse(store.shouldPlayOnce(key("post5"), trigger: 3), "unchanged trigger must not play")
    }

    func testChangedTriggerPlaysExactlyOnceAndSurvivesScrollBack() {
        let store = LiveLayerStore()
        _ = store.shouldPlayOnce(key("post5"), trigger: 3)
        XCTAssertTrue(store.shouldPlayOnce(key("post5"), trigger: 4), "a tap plays")
        // Scrolled away and back: the cell asks again with the same trigger.
        XCTAssertFalse(store.shouldPlayOnce(key("post5"), trigger: 4), "a played trigger never replays")
        XCTAssertTrue(store.shouldPlayOnce(key("post5"), trigger: 5), "the next tap plays again")
    }

    func testItemsKeepSeparateRecords() {
        let store = LiveLayerStore()
        _ = store.shouldPlayOnce(key("a"), trigger: 0)
        XCTAssertFalse(store.shouldPlayOnce(key("b"), trigger: 1), "b is first seen, whatever a recorded")
        XCTAssertTrue(store.shouldPlayOnce(key("a"), trigger: 1))
    }

    func testLoopContinuesByWallClock() {
        let store = LiveLayerStore()
        XCTAssertEqual(store.loopPhase(key("spinner"), duration: 1, now: 10.0), 0, "first call starts the clock")
        XCTAssertEqual(store.loopPhase(key("spinner"), duration: 1, now: 12.7), 0.7, accuracy: 1e-9)
        XCTAssertEqual(store.loopPhase(key("spinner"), duration: 1.5, now: 100.75), 0.75, accuracy: 1e-9)
    }

    func testLoopWithoutDurationStaysAtZero() {
        let store = LiveLayerStore()
        _ = store.loopPhase(key("x"), duration: 0, now: 1)
        XCTAssertEqual(store.loopPhase(key("x"), duration: 0, now: 5), 0)
    }

    func testLeastRecentlyUsedRecordsAreEvictedPastCapacity() {
        let store = LiveLayerStore(capacity: 4)
        for item in ["a", "b", "c", "d"] { _ = store.shouldPlayOnce(key(item), trigger: 0) }
        _ = store.shouldPlayOnce(key("a"), trigger: 0)  // a is now the most recent of the four
        _ = store.shouldPlayOnce(key("e"), trigger: 0)  // 5 > 4: drop down to 3, the oldest two (b, c)
        XCTAssertEqual(store.count, 3)
        XCTAssertTrue(store.shouldPlayOnce(key("a"), trigger: 1), "a kept its baseline")
        XCTAssertFalse(store.shouldPlayOnce(key("b"), trigger: 1), "b was evicted, so it counts as first seen")
    }
}
