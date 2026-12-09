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
        let provider = layout.provider
        guard gridSpan != nil, let grid = provider as? GridLayoutProvider else { return provider }
        return SpanGridLayoutProvider(columns: grid.columns, spacing: grid.spacing)
    }
}
#endif
