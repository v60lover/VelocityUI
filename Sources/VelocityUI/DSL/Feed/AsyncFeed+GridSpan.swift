// AsyncFeed+GridSpan.swift

#if canImport(UIKit)
import SwiftUI

extension AsyncFeed {
    /// Lets a grid tile cover several columns, or several rows with
    /// `.grid(columns:spacing:rowHeight: .fixed(_))`. A wide tile is measured at its full width.
    /// `span` must be a pure function of the item: it is read when the items change, not later.
    /// Ignored by `.vertical` and by your own `.custom` providers.
    public func gridSpan(_ span: @escaping @MainActor (Item) -> GridSpan) -> Self {
        var copy = self
        copy.gridSpan = span
        return copy
    }

    /// `.grid(columns:spacing:)` switches to the span grid once spans are set, so the plain grid
    /// keeps its own code path for every feed that never asks for spans.
    func resolvedLayoutProvider() -> any LayoutProvider {
        Self.resolvedLayoutProvider(layout: layout, hasSpans: gridSpan != nil)
    }

    static func resolvedLayoutProvider(layout: GridLayout, hasSpans: Bool) -> any LayoutProvider {
        let provider = layout.provider
        guard hasSpans, let grid = provider as? GridLayoutProvider else { return provider }
        return SpanGridLayoutProvider(columns: grid.columns, spacing: grid.spacing)
    }

    /// Per-item measure widths `warmUp` keys the layout cache with: the same widths the mounted
    /// feed measures at, so a warmed spanning tile is a cache hit at mount.
    @MainActor
    static func warmUpMeasureWidths(
        items: [Item], width: CGFloat, layout: GridLayout, gridSpan: (@MainActor (Item) -> GridSpan)?
    ) -> MeasureWidths {
        let provider = resolvedLayoutProvider(layout: layout, hasSpans: gridSpan != nil)
        let base = provider.measureWidth(availableWidth: width)
        guard let gridSpan, let grid = provider as? SpanGridLayoutProvider else { return .uniform(base) }
        return MeasureWidths(
            base: base, spacing: grid.spacing, columnSpans: items.map { grid.clamped(gridSpan($0)).columns })
    }
}
#endif
