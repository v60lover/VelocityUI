// SpanGridPlacement.swift

import CoreGraphics

/// Frames for a grid whose tiles may span several columns, and several rows when the row height
/// is fixed. A tile that does not fit at the cursor waits while later tiles fill the row, then
/// goes into the next row — so holes appear only at the end and a tile is never pushed far back.
struct SpanGridPlacement: Sendable {
    let frames: [CGRect]
    /// Row of each item's top edge.
    let rowOf: [Int]
    /// Item indices grouped by row (ascending index inside a row); row `r` is
    /// `rowMembers[rowStart[r]..<rowStart[r + 1]]`.
    let rowMembers: [Int]
    let rowStart: [Int]
    /// `nil` means variable row height: each row is as tall as its tallest tile.
    let rowHeight: CGFloat?

    var rowCount: Int { rowStart.count - 1 }

    /// `heights` are measured tile heights (ignored when `rowHeight` is set). A missing span is
    /// `.one`; column spans are clamped to `columns`. Row spans need a fixed `rowHeight`.
    static func place(
        heights: [CGFloat],
        spans: [GridSpan],
        columns: Int,
        spacing: CGFloat,
        availableWidth: CGFloat,
        rowHeight: CGFloat?
    ) -> SpanGridPlacement {
        let columns = max(1, columns)
        let spacing = max(0, spacing)
        let clamped = heights.indices.map { i -> GridSpan in
            let s = i < spans.count ? spans[i] : .one
            assert(rowHeight != nil || s.rows == 1, "SpanGridPlacement: a row span needs a fixed row height")
            return GridSpan(columns: min(s.columns, columns), rows: rowHeight == nil ? 1 : s.rows)
        }
        var placer = Placer(columns: columns, spans: clamped)
        placer.run()

        let colWidth = GridLayoutProvider.colWidth(availableWidth: availableWidth, columns: columns, spacing: spacing)
        let (rowMembers, rowStart) = groupByRow(placer.row)
        let rowTops = Self.rowTops(
            heights: heights, rowMembers: rowMembers, rowStart: rowStart, spacing: spacing, rowHeight: rowHeight)
        var frames = [CGRect]()
        frames.reserveCapacity(heights.count)
        for i in heights.indices {
            let s = clamped[i]
            let width = MeasureWidths.spanWidth(columns: s.columns, columnWidth: colWidth, spacing: spacing)
            let height = rowHeight.map { CGFloat(s.rows) * $0 + CGFloat(s.rows - 1) * spacing } ?? heights[i]
            let x = CGFloat(placer.col[i]) * (colWidth + spacing)
            frames.append(CGRect(x: x, y: rowTops[placer.row[i]], width: width, height: height))
        }
        return SpanGridPlacement(
            frames: frames, rowOf: placer.row, rowMembers: rowMembers, rowStart: rowStart, rowHeight: rowHeight)
    }

    /// Sets `frames[index]` to `newHeight`. Only with variable row height, and only a change in the
    /// row's tallest tile moves anything: every tile in a later row shifts by that delta.
    /// Returns the delta (0 with a fixed row height, where heights come from the grid).
    func refine(_ frames: inout [CGRect], at index: Int, newHeight: CGFloat) -> CGFloat {
        guard rowHeight == nil, index >= 0, index < frames.count, index < rowOf.count else { return 0 }
        let row = rowOf[index]
        let members = rowMembers[rowStart[row]..<rowStart[row + 1]]
        var oldMax: CGFloat = 0
        for i in members { oldMax = max(oldMax, frames[i].height) }
        frames[index].size.height = newHeight
        var newMax: CGFloat = 0
        for i in members { newMax = max(newMax, frames[i].height) }
        let delta = newMax - oldMax
        guard delta != 0 else { return 0 }
        for k in rowStart[row + 1]..<rowMembers.count { frames[rowMembers[k]].origin.y += delta }
        return delta
    }

    /// Counting sort of item indices by row: stable, so indices stay ascending inside a row.
    private static func groupByRow(_ rowOf: [Int]) -> (members: [Int], start: [Int]) {
        let rowCount = (rowOf.max() ?? -1) + 1
        var start = [Int](repeating: 0, count: rowCount + 1)
        for r in rowOf { start[r + 1] += 1 }
        for r in 0..<rowCount { start[r + 1] += start[r] }
        var next = start
        var members = [Int](repeating: 0, count: rowOf.count)
        for (i, r) in rowOf.enumerated() {
            members[next[r]] = i
            next[r] += 1
        }
        return (members, start)
    }

    private static func rowTops(
        heights: [CGFloat], rowMembers: [Int], rowStart: [Int], spacing: CGFloat, rowHeight: CGFloat?
    ) -> [CGFloat] {
        let rowCount = rowStart.count - 1
        if let rowHeight {
            return (0..<rowCount).map { CGFloat($0) * (rowHeight + spacing) }
        }
        var tops = [CGFloat](repeating: 0, count: rowCount)
        var top: CGFloat = 0
        for r in 0..<rowCount {
            tops[r] = top
            var rowMax: CGFloat = 0
            for k in rowStart[r]..<rowStart[r + 1] { rowMax = max(rowMax, heights[rowMembers[k]]) }
            top += rowMax + spacing
        }
        return tops
    }
}

/// Occupancy-grid walk behind `SpanGridPlacement.place`.
private struct Placer {
    let columns: Int
    let spans: [GridSpan]
    var row: [Int]
    var col: [Int]
    /// Row-major cell flags; rows past the end are free.
    private var occupied: [Bool] = []
    private var cursor = 0
    /// Tiles that did not fit at the cursor, in data order.
    private var waiting: [Int] = []

    init(columns: Int, spans: [GridSpan]) {
        self.columns = columns
        self.spans = spans
        row = [Int](repeating: 0, count: spans.count)
        col = [Int](repeating: 0, count: spans.count)
    }

    mutating func run() {
        for i in spans.indices {
            if isFull(cursor) { advance() }
            if tryPlace(i) { continue }
            if waiting.isEmpty {
                waiting.append(i)
                continue
            }
            // A second tile does not fit either: close the row (leaving its hole) so a waiting
            // tile is never pushed back more than one row.
            advance()
            if !tryPlace(i) { waiting.append(i) }
        }
        while !waiting.isEmpty { advance() }
    }

    /// Moves to the next row that is not full; waiting tiles take their places there first.
    private mutating func advance() {
        repeat {
            cursor += 1
            let pending = waiting
            waiting.removeAll(keepingCapacity: true)
            for i in pending where !tryPlace(i) { waiting.append(i) }
        } while isFull(cursor)
    }

    /// Leftmost slot in the cursor row where every cell of the span is free.
    private mutating func tryPlace(_ i: Int) -> Bool {
        let span = spans[i]
        for c in 0...(columns - span.columns) where isFree(row: cursor, col: c, span: span) {
            mark(row: cursor, col: c, span: span)
            row[i] = cursor
            col[i] = c
            return true
        }
        return false
    }

    private func isFree(row r: Int, col c: Int, span: GridSpan) -> Bool {
        for rr in r..<(r + span.rows) {
            for cc in c..<(c + span.columns) {
                let k = rr * columns + cc
                if k < occupied.count, occupied[k] { return false }
            }
        }
        return true
    }

    private mutating func mark(row r: Int, col c: Int, span: GridSpan) {
        let needed = (r + span.rows) * columns
        if occupied.count < needed { occupied.append(contentsOf: repeatElement(false, count: needed - occupied.count)) }
        for rr in r..<(r + span.rows) {
            for cc in c..<(c + span.columns) { occupied[rr * columns + cc] = true }
        }
    }

    private func isFull(_ r: Int) -> Bool {
        for c in 0..<columns {
            let k = r * columns + c
            if k >= occupied.count || !occupied[k] { return false }
        }
        return true
    }
}
