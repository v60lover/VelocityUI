// MeasureWidths.swift

import CoreGraphics

/// Width to measure each item at. One width for every layout except a span grid, where a tile
/// spanning n columns is measured (and its text wrapped) at the full width it is drawn at.
struct MeasureWidths: Sendable {
    let base: CGFloat
    let spacing: CGFloat
    /// Column span per index; missing or 1 means `base`.
    let columnSpans: [Int]

    static func uniform(_ width: CGFloat) -> MeasureWidths {
        MeasureWidths(base: width, spacing: 0, columnSpans: [])
    }

    func width(at index: Int) -> CGFloat {
        guard index >= 0, index < columnSpans.count else { return base }
        return Self.spanWidth(columns: columnSpans[index], columnWidth: base, spacing: spacing)
    }

    /// Single formula for a tile's width, shared by placement and measurement so a tile is never
    /// measured at one width and drawn at another.
    static func spanWidth(columns: Int, columnWidth: CGFloat, spacing: CGFloat) -> CGFloat {
        let n = max(1, columns)
        return CGFloat(n) * columnWidth + CGFloat(n - 1) * spacing
    }
}
