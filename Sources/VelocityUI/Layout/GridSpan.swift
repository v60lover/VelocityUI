// GridSpan.swift

import CoreGraphics

/// How many grid columns and rows one tile covers, set per item with `AsyncFeed.gridSpan(_:)`.
/// Columns are clamped to the grid's column count. Rows above 1 need a fixed row height
/// (`.grid(columns:spacing:rowHeight: .fixed(_))`); in a flexible-height grid they are a debug
/// assertion and lay out as 1 row.
public struct GridSpan: Sendable, Hashable {
    public let columns: Int
    public let rows: Int

    /// Both values are clamped to at least 1.
    public init(columns: Int, rows: Int = 1) {
        self.columns = max(1, columns)
        self.rows = max(1, rows)
    }

    /// A normal single-cell tile.
    public static let one = GridSpan(columns: 1, rows: 1)
}

/// Row height of a grid: as tall as each row's tallest tile, or one fixed height for every row.
public enum GridRowHeight: Sendable, Hashable {
    case flexible
    /// Every row is this many points tall; required for tiles that span several rows.
    case fixed(CGFloat)
}
