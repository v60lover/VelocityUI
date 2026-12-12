// GridLayout.swift

import CoreGraphics

/// Declares the layout strategy for a feed or grid: `.vertical(...)` or `.grid(...)`.
public struct GridLayout: Sendable {
    /// The strategy that places items; custom strategies are not public in v1.
    let provider: any LayoutProvider

    init(provider: any LayoutProvider) { self.provider = provider }

    /// One full-width column with `spacing` between items.
    public static func vertical(spacing: CGFloat = 8) -> GridLayout {
        GridLayout(provider: VerticalLayoutProvider(spacing: spacing))
    }

    /// Row-major grid: `columns` fixed-width columns, ragged final row, top-aligned. Cells measure
    /// at column width, not the full container width.
    public static func grid(columns: Int, spacing: CGFloat = 8) -> GridLayout {
        #if DEBUG
        assert(columns >= 1, "GridLayout.grid: columns must be >= 1, got \(columns)")
        assert(spacing >= 0, "GridLayout.grid: spacing must be >= 0, got \(spacing)")
        #endif
        return GridLayout(provider: GridLayoutProvider(columns: columns, spacing: spacing))
    }

    static func custom(_ provider: any LayoutProvider) -> GridLayout { GridLayout(provider: provider) }
}

extension GridLayout {
    /// Row-major grid that can hold tiles spanning several columns, and with `.fixed` row height
    /// several rows (spans come from `AsyncFeed.gridSpan(_:)`). A tile that does not fit in the
    /// current row waits while later tiles fill it, so holes appear only at the end.
    public static func grid(columns: Int, spacing: CGFloat = 8, rowHeight: GridRowHeight) -> GridLayout {
        switch rowHeight {
        case .flexible:
            return .custom(SpanGridLayoutProvider(columns: columns, spacing: spacing))
        case .fixed(let height):
            return .custom(SpanGridLayoutProvider(columns: columns, spacing: spacing, rowHeight: height))
        }
    }
}
