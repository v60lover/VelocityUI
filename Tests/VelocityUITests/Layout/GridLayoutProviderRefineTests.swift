// GridLayoutProviderRefineTests.swift

import XCTest
@_spi(Diagnostics) @testable import VelocityUI

final class GridLayoutProviderRefineTests: XCTestCase {

    private let provider = GridLayoutProvider(columns: 3, spacing: 8)

    private func layouts(_ heights: [CGFloat]) -> [ResolvedLayout] {
        heights.map { ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: 100, height: $0)) }
    }

    private func frames(_ heights: [CGFloat]) -> [CGRect] {
        provider.frames(for: layouts(heights), availableWidth: 320)
    }

    func testRefineTallestInRow_keepsSiblingsAndShiftsRowsBelowByRowMaxDelta() {
        var f = frames([CGFloat](repeating: 100, count: 9))
        let before = f
        let delta = provider.refineFrame(&f, at: 0, newHeight: 150)
        XCTAssertEqual(delta, 50, accuracy: 0.001)
        XCTAssertEqual(f[0].height, 150)
        for i in 1...2 {
            XCTAssertEqual(f[i], before[i], "same-row sibling \(i) must not move or resize")
        }
        for i in 3..<9 {
            XCTAssertEqual(f[i].minY, before[i].minY + 50, accuracy: 0.001, "item \(i) must shift by the row-max delta")
        }
    }

    func testRefineNonTallestItem_returnsZeroAndMovesNothingBelow() {
        var f = frames([150, 100, 100, 100, 100, 100])
        let before = f
        let delta = provider.refineFrame(&f, at: 1, newHeight: 120)
        XCTAssertEqual(delta, 0)
        XCTAssertEqual(f[1].height, 120)
        for i in [0, 2, 3, 4, 5] { XCTAssertEqual(f[i], before[i], "item \(i) must be untouched") }
    }

    func testShrinkTallest_usesRunnerUpAsNewRowMax() {
        var f = frames([150, 120, 100, 100, 100, 100])
        let delta = provider.refineFrame(&f, at: 0, newHeight: 90)
        XCTAssertEqual(delta, -30, accuracy: 0.001)
        XCTAssertEqual(f[3].minY, 120 + 8, accuracy: 0.001)
    }

    func testPartialLastRow_andOutOfBounds() {
        var f = frames([100, 100, 100, 100])
        XCTAssertEqual(provider.refineFrame(&f, at: 3, newHeight: 130), 30, accuracy: 0.001)
        XCTAssertEqual(provider.refineFrame(&f, at: 9, newHeight: 130), 0)
        XCTAssertEqual(provider.refineFrame(&f, at: -1, newHeight: 130), 0)
        XCTAssertEqual(provider.contentHeight(for: f), 100 + 8 + 130, accuracy: 0.001)
    }

    func testAscendingRefineSequence_matchesFullRebuild() {
        for count in [1, 2, 3, 7, 12, 13] {
            let estimate = [CGFloat](repeating: 300, count: count)
            let real = (0..<count).map { CGFloat(40 + ($0 * 97 + count * 31) % 360) }
            var f = frames(estimate)
            var total = provider.contentHeight(for: f)
            for i in 0..<count {
                total += provider.refineFrame(&f, at: i, newHeight: real[i])
            }
            let rebuilt = frames(real)
            XCTAssertEqual(f.count, rebuilt.count)
            for i in 0..<count {
                XCTAssertEqual(f[i].minY, rebuilt[i].minY, accuracy: 0.001, "count \(count) item \(i) minY")
                XCTAssertEqual(f[i].height, rebuilt[i].height, accuracy: 0.001, "count \(count) item \(i) height")
            }
            XCTAssertEqual(provider.contentHeight(for: f), provider.contentHeight(for: rebuilt), accuracy: 0.001)
            XCTAssertEqual(total, provider.contentHeight(for: rebuilt), accuracy: 0.001,
                           "incremental sum of returned deltas must equal rebuilt contentHeight (count \(count))")
        }
    }

    func testOneColumn_matchesVerticalRefine() {
        let g = GridLayoutProvider(columns: 1, spacing: 8)
        let v = VerticalLayoutProvider(spacing: 8)
        let ls = layouts([100, 50, 200, 80])
        var gf = g.frames(for: ls, availableWidth: 320)
        var vf = v.frames(for: ls, availableWidth: 320)
        for (i, h) in [CGFloat(150), 20, 200, 90].enumerated() {
            XCTAssertEqual(g.refineFrame(&gf, at: i, newHeight: h), v.refineFrame(&vf, at: i, newHeight: h), accuracy: 0.001)
        }
        XCTAssertEqual(gf, vf)
    }
}
