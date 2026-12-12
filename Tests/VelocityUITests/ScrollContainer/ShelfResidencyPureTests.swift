// ShelfResidencyPureTests.swift

import XCTest
import CoreGraphics
@_spi(Diagnostics) @testable import VelocityUI

final class ShelfResidencyPureTests: XCTestCase {

    private func key(_ id: Int) -> BlockKey { BlockKey(itemID: id, index: 0) }

    /// 20 cards of width 100, no spacing: card i spans [100i, 100i + 100).
    private func frames(count: Int = 20) -> [CGRect] {
        (0..<count).map { CGRect(x: CGFloat($0) * 100, y: 0, width: 100, height: 50) }
    }

    // MARK: - Gate

    func testGateReportsEnteredAndExited() {
        let t = ShelfResidencyGate.transition(resident: [key(1), key(2)], window: [key(2), key(3), key(4)])
        XCTAssertEqual(t.entered, [key(3), key(4)])
        XCTAssertEqual(Set(t.exited), [key(1)])
    }

    func testGateIsEmptyWhenWindowMatchesResidents() {
        let t = ShelfResidencyGate.transition(resident: [key(1), key(2)], window: [key(2), key(1)])
        XCTAssertTrue(t.isEmpty)
    }

    func testGateEntersNothingWhenWindowIsEmptyAndExitsAll() {
        let t = ShelfResidencyGate.transition(resident: [key(1), key(2)], window: [])
        XCTAssertTrue(t.entered.isEmpty)
        XCTAssertEqual(Set(t.exited), [key(1), key(2)])
    }

    func testWindowRangeWidensViewportByLookahead() {
        let shelves = (0..<10).map { CGRect(x: 0, y: CGFloat($0) * 200, width: 320, height: 180) }
        XCTAssertEqual(
            ShelfResidencyGate.windowRange(shelfFrames: shelves, viewportTop: 400, viewportBottom: 800, lookahead: 0),
            2..<4)
        XCTAssertEqual(
            ShelfResidencyGate.windowRange(shelfFrames: shelves, viewportTop: 400, viewportBottom: 800, lookahead: 200),
            1..<5)
    }

    // MARK: - Card boundary tracker

    func testTrackerReportsOnlyWhenLeadingCardChanges() {
        var tracker = ShelfCardBoundaryTracker()
        let f = frames()
        XCTAssertEqual(tracker.crossing(offsetX: 0, frames: f), 0, "first call reports")
        var crossings = 0
        for x in stride(from: 0.0, through: 999.0, by: 1.0) where tracker.crossing(offsetX: x, frames: f) != nil {
            crossings += 1
        }
        XCTAssertEqual(crossings, 9, "1000 one-point steps cross 9 card boundaries, not 1000 frames")
        XCTAssertEqual(tracker.leadingCard, 9)
    }

    func testTrackerReportsBackwardCrossingAndIgnoresEmptyFrames() {
        var tracker = ShelfCardBoundaryTracker()
        XCTAssertNil(tracker.crossing(offsetX: 0, frames: []))
        _ = tracker.crossing(offsetX: 450, frames: frames())
        XCTAssertEqual(tracker.crossing(offsetX: 250, frames: frames()), 2)
        tracker.reset()
        XCTAssertNil(tracker.leadingCard)
    }

    // MARK: - Offset store

    func testOffsetStoreKeepsOffsetPerKeyAndDefaultsToZero() {
        var store = ShelfOffsetStore()
        store.save(120, for: key(1))
        XCTAssertEqual(store.offset(for: key(1)), 120)
        XCTAssertEqual(store.offset(for: key(2)), 0)
        store.save(0, for: key(1))
        XCTAssertEqual(store.count, 0, "an offset of zero is the default and is not stored")
    }
}
