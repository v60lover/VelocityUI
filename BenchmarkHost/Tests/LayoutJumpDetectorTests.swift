// LayoutJumpDetectorTests.swift

import XCTest
@testable import BenchmarkHost

final class LayoutJumpDetectorTests: XCTestCase {
    /// Rows 0-3 stacked 300 pt apart, with `extra` added to rows from `from` on.
    private func tops(shiftFrom from: Int = 99, by extra: CGFloat = 0) -> [Int: CGFloat] {
        Dictionary(uniqueKeysWithValues: (0..<4).map { ($0, CGFloat($0) * 300 + ($0 >= from ? extra : 0)) })
    }

    func testScrollingAtAnyUnevenSpeedIsNotAJump() {
        var d = LayoutJumpDetector()
        var offset: CGFloat = 0
        for step in [50, 0, 100, 50, 7, 93, 0, 0, 50] as [CGFloat] {
            offset += step
            d.feed(tops: tops(), offsetY: offset)
        }
        XCTAssertEqual(d.jumpCount, 0)
        XCTAssertEqual(d.framesChecked, 8)
    }

    func testRowGrowingInsideTheViewportIsOneJumpOfItsSize() {
        var d = LayoutJumpDetector()
        d.feed(tops: tops(), offsetY: 0)
        d.feed(tops: tops(), offsetY: 10)
        d.feed(tops: tops(shiftFrom: 2, by: 220), offsetY: 20)
        d.feed(tops: tops(shiftFrom: 2, by: 220), offsetY: 30)
        XCTAssertEqual(d.jumpCount, 1)
        XCTAssertEqual(d.maxJump, 220, accuracy: 0.01)
    }

    func testSubPixelRoundingIsNotAJump() {
        var d = LayoutJumpDetector()
        d.feed(tops: tops(), offsetY: 0)
        d.feed(tops: tops(shiftFrom: 3, by: 0.33), offsetY: 10)
        XCTAssertEqual(d.jumpCount, 0)
    }

    func testRowsEnteringAndLeavingAreNotCompared() {
        var d = LayoutJumpDetector()
        d.feed(tops: [0: 0, 1: 300], offsetY: 0)
        d.feed(tops: [1: 300, 2: 900], offsetY: 50)
        XCTAssertEqual(d.framesChecked, 0, "one shared row cannot show rows moving apart")
    }
}
