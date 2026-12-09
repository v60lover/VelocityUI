// SpanVisibilityIndex.swift

import CoreGraphics

/// Visible-range lookup for frames that are only roughly in index order (a span grid moves a
/// waiting tile below later tiles). Two arrays built once make both ends binary-searchable:
/// `runningMaxBottom` and `suffixMinTop` never decrease, even where raw `minY`/`maxY` do.
struct SpanVisibilityIndex: Sendable {
    /// `runningMaxBottom[i]` = max `maxY` over items `0...i`.
    private(set) var runningMaxBottom: [CGFloat] = []
    /// `suffixMinTop[i]` = min `minY` over items `i..<count`.
    private(set) var suffixMinTop: [CGFloat] = []

    init(frames: [CGRect]) {
        rebuild(frames: frames)
    }

    /// Recomputes both arrays after frames moved, reusing their storage when the count is unchanged.
    mutating func rebuild(frames: [CGRect]) {
        if runningMaxBottom.count != frames.count {
            runningMaxBottom = [CGFloat](repeating: 0, count: frames.count)
            suffixMinTop = [CGFloat](repeating: 0, count: frames.count)
        }
        var running = -CGFloat.infinity
        for i in frames.indices {
            running = max(running, frames[i].maxY)
            runningMaxBottom[i] = running
        }
        var suffix = CGFloat.infinity
        for i in frames.indices.reversed() {
            suffix = min(suffix, frames[i].minY)
            suffixMinTop[i] = suffix
        }
    }

    /// Smallest contiguous range holding every item that overlaps `[top, bottom)`; it may also
    /// hold a few items just outside. No allocation, two binary searches.
    func visibleRange(top: CGFloat, bottom: CGFloat) -> Range<Int> {
        let start = firstIndex(in: runningMaxBottom) { $0 > top }
        let end = firstIndex(in: suffixMinTop) { $0 >= bottom }
        return start < end ? start..<end : 0..<0
    }

    /// Lowest edge of any item, so a tall tile that is not last still counts.
    var contentHeight: CGFloat { runningMaxBottom.last ?? 0 }

    /// First index where `isAbove` holds; `values` is non-decreasing, so it is a partition point.
    private func firstIndex(in values: [CGFloat], where isAbove: (CGFloat) -> Bool) -> Int {
        var lo = 0, hi = values.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if isAbove(values[mid]) { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }
}
