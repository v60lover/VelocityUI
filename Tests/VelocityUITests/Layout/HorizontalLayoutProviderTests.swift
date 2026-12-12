// HorizontalLayoutProviderTests.swift

import XCTest
@_spi(Diagnostics) @testable import VelocityUI

final class HorizontalLayoutProviderTests: XCTestCase {

    private let provider = HorizontalLayoutProvider(spacing: 8, height: 160)

    private func layouts(_ widths: [CGFloat]) -> [ResolvedLayout] {
        widths.map { ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: $0, height: 999)) }
    }

    // MARK: - frames

    func testEmpty() {
        XCTAssertTrue(provider.frames(for: [], availableWidth: 375).isEmpty)
        XCTAssertEqual(provider.contentHeight(for: []), 0)
    }

    func testSingleCard() {
        let frames = provider.frames(for: layouts([100]), availableWidth: 375)
        XCTAssertEqual(frames, [CGRect(x: 0, y: 0, width: 100, height: 160)])
        XCTAssertEqual(provider.contentHeight(for: frames), 160)
    }

    func testMixedWidths_spacingBetweenCardsOnly() {
        let frames = provider.frames(for: layouts([100, 50, 200]), availableWidth: 375)
        XCTAssertEqual(frames, [
            CGRect(x: 0, y: 0, width: 100, height: 160),
            CGRect(x: 108, y: 0, width: 50, height: 160),
            CGRect(x: 166, y: 0, width: 200, height: 160),
        ])
    }

    // MARK: - append

    func testAppend_leavesPriorFramesByteIdentical() {
        var frames = provider.frames(for: layouts([100, 50]), availableWidth: 375)
        let before = frames
        provider.append(layouts([70])[0], to: &frames)
        XCTAssertEqual(Array(frames.prefix(2)), before)
        XCTAssertEqual(frames[2], CGRect(x: 166, y: 0, width: 70, height: 160))
        XCTAssertEqual(frames, provider.frames(for: layouts([100, 50, 70]), availableWidth: 375))
    }

    func testAppend_toEmptyStartsAtZero() {
        var frames = [CGRect]()
        provider.append(layouts([40])[0], to: &frames)
        XCTAssertEqual(frames, [CGRect(x: 0, y: 0, width: 40, height: 160)])
    }

    // MARK: - refine

    func testRefineFrame_isNoOpAndNeverTouchesY() {
        var frames = provider.frames(for: layouts([100, 50]), availableWidth: 375)
        let before = frames
        XCTAssertEqual(provider.refineFrame(&frames, at: 0, newHeight: 300), 0)
        XCTAssertEqual(frames, before)
    }

    func testRefineWidth_shiftsLaterCardsOnXAndReturnsDelta() {
        var frames = provider.frames(for: layouts([100, 50, 200]), availableWidth: 375)
        let delta = provider.refineWidth(&frames, at: 1, newWidth: 80)
        XCTAssertEqual(delta, 30)
        XCTAssertEqual(frames[0], CGRect(x: 0, y: 0, width: 100, height: 160))
        XCTAssertEqual(frames[1], CGRect(x: 108, y: 0, width: 80, height: 160))
        XCTAssertEqual(frames[2], CGRect(x: 196, y: 0, width: 200, height: 160))
        XCTAssertEqual(provider.refineWidth(&frames, at: 9, newWidth: 1), 0)
    }

    // MARK: - visible range on X

    func testVisibleRange_matchesBruteForce() {
        let frames = provider.frames(for: layouts(Array(repeating: 60, count: 40)), availableWidth: 375)
        for left in stride(from: CGFloat(-20), through: 2800, by: 37) {
            for width in [CGFloat(0), 1, 100, 375] {
                let right = left + width
                let range = provider.visibleIndexRange(in: frames, viewportTop: left, viewportBottom: right)
                let expected = frames.indices.filter { frames[$0].maxX > left && frames[$0].minX < right }
                XCTAssertEqual(Array(range), expected, "left=\(left) right=\(right)")
            }
        }
    }

    func testVisibleRange_emptyWindowOnZeroWidthCard_doesNotTrap() {
        let frames = [CGRect(x: 10, y: 0, width: 0, height: 160)]
        XCTAssertTrue(provider.visibleIndexRange(in: frames, viewportTop: 10, viewportBottom: 10).isEmpty)
    }

    // MARK: - axis-generic search equals the pre-extraction vertical search

    func testVerticalAxisPrimitives_matchLegacyReference() {
        var frames = [CGRect]()
        var y: CGFloat = 0
        for h: CGFloat in [10, 0, 30, 0, 0, 25, 5, 40] {
            frames.append(CGRect(x: 0, y: y, width: 50, height: h))
            y += h + 4
        }
        func legacyMaxY(_ v: CGFloat) -> Int {
            var lo = 0, hi = frames.count
            while lo < hi { let m = (lo + hi) >> 1; if frames[m].maxY <= v { lo = m + 1 } else { hi = m } }
            return lo
        }
        func legacyMinY(_ v: CGFloat) -> Int {
            var lo = 0, hi = frames.count
            while lo < hi { let m = (lo + hi) >> 1; if frames[m].minY < v { lo = m + 1 } else { hi = m } }
            return lo
        }
        for v in stride(from: CGFloat(-5), through: 200, by: 1) {
            XCTAssertEqual(VerticalLayoutProvider.firstIndex(in: frames, maxYGreaterThan: v), legacyMaxY(v))
            XCTAssertEqual(VerticalLayoutProvider.firstIndex(in: frames, minYNotLessThan: v), legacyMinY(v))
            let first = legacyMaxY(v), end = legacyMinY(v + 20)
            XCTAssertEqual(
                VerticalLayoutProvider.visibleIndexRange(in: frames, viewportTop: v, viewportBottom: v + 20),
                first..<max(first, end))
        }
    }
}
