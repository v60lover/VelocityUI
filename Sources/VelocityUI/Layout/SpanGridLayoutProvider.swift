// SpanGridLayoutProvider.swift

import CoreGraphics

/// Grid whose tiles may span several columns, or columns and rows with a fixed `rowHeight`.
/// `FeedScrollView` recognises it and keeps a `SpanGridPlacement` plus `SpanVisibilityIndex`
/// next to its frames, fed with per-item spans. The `LayoutProvider` methods below are only the
/// span-less fallback (every tile `.one`) for callers that hold nothing but frames.
struct SpanGridLayoutProvider: LayoutProvider, Sendable {
    let columns: Int
    let spacing: CGFloat
    /// `nil` = variable row height; row spans need a fixed height.
    let rowHeight: CGFloat?

    init(columns: Int, spacing: CGFloat = 8, rowHeight: CGFloat? = nil) {
        self.columns = max(1, columns)
        self.spacing = max(0, spacing)
        self.rowHeight = rowHeight.map { max(0, $0) }
    }

    /// Columns clamped to the grid. Every site that reads a span goes through this, so warm-up,
    /// measurement and placement agree on a span wider than the grid.
    func clamped(_ span: GridSpan) -> GridSpan {
        GridSpan(columns: min(span.columns, columns), rows: span.rows)
    }

    func placement(heights: [CGFloat], spans: [GridSpan], availableWidth: CGFloat) -> SpanGridPlacement {
        SpanGridPlacement.place(
            heights: heights, spans: spans, columns: columns, spacing: spacing,
            availableWidth: availableWidth, rowHeight: rowHeight)
    }

    nonisolated func frames(for layouts: [ResolvedLayout], availableWidth: CGFloat) -> [CGRect] {
        placement(heights: layouts.map(\.totalFrame.height), spans: [], availableWidth: availableWidth).frames
    }

    /// Fallback only: builds the index per call. `FeedScrollView` uses its cached index instead.
    nonisolated func visibleIndexRange(in frames: [CGRect], viewportTop: CGFloat, viewportBottom: CGFloat) -> Range<Int> {
        SpanVisibilityIndex(frames: frames).visibleRange(top: viewportTop, bottom: viewportBottom)
    }

    nonisolated func contentHeight(for frames: [CGRect]) -> CGFloat {
        frames.reduce(0) { max($0, $1.maxY) }
    }

    nonisolated func measureWidth(availableWidth: CGFloat) -> CGFloat {
        GridLayoutProvider.colWidth(availableWidth: availableWidth, columns: columns, spacing: spacing)
    }

    /// Fallback with every tile `.one`: a plain-grid refine, or nothing when rows are fixed.
    nonisolated func refineFrame(_ frames: inout [CGRect], at index: Int, newHeight: CGFloat) -> CGFloat {
        guard rowHeight == nil else { return 0 }
        return GridLayoutProvider(columns: columns, spacing: spacing).refineFrame(&frames, at: index, newHeight: newHeight)
    }
}
