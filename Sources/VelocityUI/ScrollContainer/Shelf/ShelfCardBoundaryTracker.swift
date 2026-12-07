// ShelfCardBoundaryTracker.swift

import CoreGraphics

/// Reports when a shelf's leading visible card changes, so the inner ring advances once per card
/// boundary instead of once per scroll frame. O(log n), no allocation.
struct ShelfCardBoundaryTracker {
    private(set) var leadingCard: Int?

    /// The new leading card index if `offsetX` crossed a card boundary since the last call, else
    /// `nil`. The first call always reports.
    mutating func crossing(offsetX: CGFloat, frames: [CGRect]) -> Int? {
        guard !frames.isEmpty else { return nil }
        let leading = LayoutAxis.horizontal.firstIndex(in: frames, maxEdgeGreaterThan: offsetX)
        guard leading != leadingCard else { return nil }
        leadingCard = leading
        return leading
    }

    mutating func reset() { leadingCard = nil }
}
