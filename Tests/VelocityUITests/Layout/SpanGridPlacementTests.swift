// SpanGridPlacementTests.swift

import XCTest
@_spi(Diagnostics) @testable import VelocityUI

final class SpanGridPlacementTests: XCTestCase {

    /// 3 columns of exactly 100pt with 1pt spacing.
    private let width: CGFloat = 302
    private let columns = 3
    private let spacing: CGFloat = 1

    private struct SeededGenerator: RandomNumberGenerator {
        private var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state = state &+ 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private func place(
        _ spans: [GridSpan], heights: [CGFloat]? = nil, rowHeight: CGFloat? = nil
    ) -> SpanGridPlacement {
        SpanGridPlacement.place(
            heights: heights ?? Array(repeating: 100, count: spans.count), spans: spans,
            columns: columns, spacing: spacing, availableWidth: width, rowHeight: rowHeight)
    }

    private func cells(_ p: SpanGridPlacement) -> [(row: Int, col: Int)] {
        p.frames.indices.map { (p.rowOf[$0], Int(p.frames[$0].minX / 101)) }
    }

    // MARK: - Placement

    func testPromoWaitsUntilTheRowIsFull() {
        var spans = Array(repeating: GridSpan.one, count: 11)
        spans[7] = GridSpan(columns: 3)
        let p = place(spans)
        XCTAssertEqual(p.rowOf, [0, 0, 0, 1, 1, 1, 2, 3, 2, 2, 4], "8 and 9 fill row 2, the promo goes right after")
        XCTAssertEqual(p.frames[7], CGRect(x: 0, y: 303, width: 302, height: 100))
        XCTAssertEqual(p.frames[10], CGRect(x: 0, y: 404, width: 100, height: 100))
    }

    func testTwoByTwoInSquareGrid() {
        var spans = Array(repeating: GridSpan.one, count: 8)
        spans[3] = GridSpan(columns: 2, rows: 2)
        let p = place(spans, rowHeight: 100)
        let got = cells(p).map { "\($0.row),\($0.col)" }
        XCTAssertEqual(got, ["0,0", "0,1", "0,2", "1,0", "1,2", "2,2", "3,0", "3,1"])
        XCTAssertEqual(p.frames[3], CGRect(x: 0, y: 101, width: 201, height: 201))
        XCTAssertEqual(p.frames[5], CGRect(x: 202, y: 202, width: 100, height: 100))
    }

    /// A second tile that does not fit closes the row, so the first waiting tile is pushed back
    /// at most one row; the hole it leaves is the accepted cost.
    func testSecondTileThatDoesNotFitClosesTheRow() {
        let spans = [GridSpan.one, GridSpan(columns: 3), GridSpan(columns: 3), .one]
        XCTAssertEqual(place(spans).rowOf, [0, 1, 2, 3])
    }

    /// A promo at any data position: every row but the last is full, and every tile sits within
    /// `columns - 1` places of its data position in reading order.
    func testPromoAnywhere_noHoleBeforeTheEnd_boundedDisplacement() {
        for promoAt in 0..<12 {
            var spans = Array(repeating: GridSpan.one, count: 20)
            spans[promoAt] = GridSpan(columns: 3)
            let p = place(spans)
            for r in 0..<(p.rowCount - 1) {
                let used = p.rowMembers[p.rowStart[r]..<p.rowStart[r + 1]].reduce(0) { $0 + spans[$1].columns }
                XCTAssertEqual(used, columns, "promo at \(promoAt): hole in row \(r)")
            }
            let readingOrder = p.frames.indices.sorted { (p.rowOf[$0], p.frames[$0].minX) < (p.rowOf[$1], p.frames[$1].minX) }
            for (position, index) in readingOrder.enumerated() {
                XCTAssertLessThanOrEqual(abs(position - index), columns - 1, "promo at \(promoAt): item \(index)")
            }
        }
    }

    /// With every span `.one` the span grid is the plain grid, frame for frame.
    func testAllOnesMatchesGridLayoutProvider() {
        var rng = SeededGenerator(seed: 7)
        let heights = (0..<50).map { _ in CGFloat(Int.random(in: 40...220, using: &rng)) }
        let p = place(Array(repeating: .one, count: 50), heights: heights)
        let layouts = heights.map { ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: 100, height: $0)) }
        let expected = GridLayoutProvider(columns: columns, spacing: spacing).frames(for: layouts, availableWidth: width)
        XCTAssertEqual(p.frames, expected)
    }

    func testEmptyInput() {
        let p = place([])
        XCTAssertTrue(p.frames.isEmpty)
        XCTAssertEqual(p.rowCount, 0)
        XCTAssertEqual(SpanVisibilityIndex(frames: p.frames).visibleRange(top: 0, bottom: 500), 0..<0)
    }

    // MARK: - Refine

    func testRefineShiftsLaterRowsOnly() {
        var spans = Array(repeating: GridSpan.one, count: 11)
        spans[7] = GridSpan(columns: 3)
        let p = place(spans)
        var frames = p.frames
        XCTAssertEqual(p.refine(&frames, at: 8, newHeight: 130), 30)
        XCTAssertEqual(frames[6].minY, p.frames[6].minY, "same-row sibling stays")
        XCTAssertEqual(frames[9].minY, p.frames[9].minY, "same-row sibling stays")
        XCTAssertEqual(frames[7].minY, p.frames[7].minY + 30, "promo in the next row moves")
        XCTAssertEqual(frames[10].minY, p.frames[10].minY + 30)
        XCTAssertEqual(frames[5].minY, p.frames[5].minY, "earlier row stays")
        XCTAssertEqual(p.refine(&frames, at: 6, newHeight: 120), 0, "not the tallest: nothing moves")
    }

    func testRefineIsNoOpWithFixedRowHeight() {
        let p = place([.one, GridSpan(columns: 2, rows: 2), .one, .one], rowHeight: 100)
        var frames = p.frames
        XCTAssertEqual(p.refine(&frames, at: 0, newHeight: 300), 0)
        XCTAssertEqual(frames, p.frames)
    }

    // MARK: - Visibility

    func testContentHeightIsTheLowestEdge() {
        let p = place([.one, .one, GridSpan(columns: 1, rows: 3), .one], rowHeight: 100)
        XCTAssertEqual(SpanVisibilityIndex(frames: p.frames).contentHeight, 302, "the 1x3 tile ends lowest")
    }

    /// The range must hold every tile that overlaps the viewport, and only a few extra.
    func testVisibleRangeCoversBruteForce() {
        var rng = SeededGenerator(seed: 42)
        let choices: [GridSpan] = [.one, .one, .one, .one, GridSpan(columns: 2), GridSpan(columns: 3),
                                   GridSpan(columns: 2, rows: 2), GridSpan(columns: 1, rows: 2)]
        for trial in 0..<60 {
            let fixed = trial % 2 == 0
            let spans = (0..<120).map { _ -> GridSpan in
                let s = choices.randomElement(using: &rng)!
                return fixed ? s : GridSpan(columns: s.columns)
            }
            let heights = (0..<120).map { _ in CGFloat(Int.random(in: 60...180, using: &rng)) }
            let p = place(spans, heights: heights, rowHeight: fixed ? 100 : nil)
            let index = SpanVisibilityIndex(frames: p.frames)
            for _ in 0..<20 {
                let top = CGFloat(Int.random(in: -200...Int(index.contentHeight), using: &rng))
                let bottom = top + CGFloat(Int.random(in: 1...900, using: &rng))
                let visible = p.frames.indices.filter { p.frames[$0].maxY > top && p.frames[$0].minY < bottom }
                let range = index.visibleRange(top: top, bottom: bottom)
                for i in visible { XCTAssertTrue(range.contains(i), "trial \(trial): \(i) visible but outside \(range)") }
                XCTAssertLessThanOrEqual(range.count, visible.count + 4 * columns, "trial \(trial): range too wide")
            }
        }
    }
}
