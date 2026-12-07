// LayoutAxis.swift

import CoreGraphics

/// The axis a linear layout runs along. Picks which edges the binary-search primitives compare.
enum LayoutAxis: Sendable {
    case vertical
    case horizontal

    @inline(__always)
    private nonisolated func minEdge(_ frame: CGRect) -> CGFloat {
        self == .vertical ? frame.minY : frame.minX
    }

    @inline(__always)
    private nonisolated func maxEdge(_ frame: CGRect) -> CGFloat {
        self == .vertical ? frame.maxY : frame.maxX
    }

    /// First index whose max edge on this axis is `> position`. Frames must be sorted by min edge.
    nonisolated func firstIndex(in frames: [CGRect], maxEdgeGreaterThan position: CGFloat) -> Int {
        var lo = 0, hi = frames.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if maxEdge(frames[mid]) <= position { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// First index whose min edge on this axis is `>= position`. Frames must be sorted by min edge.
    nonisolated func firstIndex(in frames: [CGRect], minEdgeNotLessThan position: CGFloat) -> Int {
        var lo = 0, hi = frames.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if minEdge(frames[mid]) < position { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// Indices visible within `[start, end)` on this axis. Clamped, so an empty window over a
    /// zero-length item yields an empty range instead of trapping.
    nonisolated func visibleIndexRange(in frames: [CGRect], start: CGFloat, end: CGFloat) -> Range<Int> {
        let first = firstIndex(in: frames, maxEdgeGreaterThan: start)
        let last = firstIndex(in: frames, minEdgeNotLessThan: end)
        return first..<max(first, last)
    }
}
