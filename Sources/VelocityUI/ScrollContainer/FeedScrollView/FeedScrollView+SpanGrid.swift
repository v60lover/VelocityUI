// FeedScrollView+SpanGrid.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

/// Kept next to `resolvedFrames` while the layout is a `SpanGridLayoutProvider`: the row table
/// for refines and the visibility arrays, built once per frame rebuild, never per scroll frame.
struct SpanGridState {
    var placement: SpanGridPlacement
    var visibility: SpanVisibilityIndex
    /// Column span per index, parallel to `items` as of the last frame rebuild.
    let columnSpans: [Int]
    let spacing: CGFloat
}

extension FeedScrollView {

    // Every frame read/write below goes through these four, so a span grid and the existing
    // providers share one call shape; with no span grid they call the provider exactly as before.

    /// Each item's span for a span grid, columns clamped to the grid; `nil` for other layouts.
    /// Read before measuring: a wide tile is measured at its drawn width.
    func currentItemSpans() -> [GridSpan]? {
        guard let grid = layoutProvider as? SpanGridLayoutProvider else { return nil }
        guard let span = spanForItem else { return [] }
        return items.map { item in
            let s = span(item)
            return GridSpan(columns: min(s.columns, grid.columns), rows: s.rows)
        }
    }

    /// Measure width per index for `spans` (from `currentItemSpans`) at column width `base`.
    func measureWidths(base: CGFloat, spans: [GridSpan]?) -> MeasureWidths {
        guard let spans, let grid = layoutProvider as? SpanGridLayoutProvider else { return .uniform(base) }
        return MeasureWidths(base: base, spacing: grid.spacing, columnSpans: spans.map(\.columns))
    }

    /// Measure widths for the current frames, for work captured off the main actor.
    func measureWidths(for containerWidth: CGFloat) -> MeasureWidths {
        let base = measureWidth(for: containerWidth)
        guard let state = spanGridState else { return .uniform(base) }
        return MeasureWidths(base: base, spacing: state.spacing, columnSpans: state.columnSpans)
    }

    /// Width `items[index]` is measured and cached at. Reads the span straight from the item, so
    /// it is right even mid items-change, before frames are rebuilt.
    func measureWidth(for containerWidth: CGFloat, at index: Int) -> CGFloat {
        let base = measureWidth(for: containerWidth)
        guard let span = spanForItem, index >= 0, index < items.count,
              let grid = layoutProvider as? SpanGridLayoutProvider else { return base }
        let columns = min(span(items[index]).columns, grid.columns)
        return MeasureWidths.spanWidth(columns: columns, columnWidth: base, spacing: grid.spacing)
    }

    /// Places `layouts` and, for a span grid, rebuilds the row table and visibility arrays.
    func placeFrames(_ layouts: [ResolvedLayout], spans: [GridSpan]?, availableWidth: CGFloat) -> [CGRect] {
        guard let grid = layoutProvider as? SpanGridLayoutProvider, let spans else {
            spanGridState = nil
            return layoutProvider.frames(for: layouts, availableWidth: availableWidth)
        }
        let placement = grid.placement(
            heights: layouts.map(\.totalFrame.height), spans: spans, availableWidth: availableWidth)
        spanGridState = SpanGridState(
            placement: placement, visibility: SpanVisibilityIndex(frames: placement.frames),
            columnSpans: spans.map(\.columns), spacing: grid.spacing)
        return placement.frames
    }

    /// Scroll path: two binary searches over cached arrays for a span grid; no allocation.
    func visibleIndexRange(viewportTop: CGFloat, viewportBottom: CGFloat) -> Range<Int> {
        if let state = spanGridState, state.visibility.runningMaxBottom.count == resolvedFrames.count {
            return state.visibility.visibleRange(top: viewportTop, bottom: viewportBottom)
        }
        return layoutProvider.visibleIndexRange(
            in: resolvedFrames, viewportTop: viewportTop, viewportBottom: viewportBottom)
    }

    func naturalContentHeight() -> CGFloat {
        if let state = spanGridState, state.visibility.runningMaxBottom.count == resolvedFrames.count {
            return state.visibility.contentHeight
        }
        return layoutProvider.contentHeight(for: resolvedFrames)
    }

    /// Folds a measured height into `resolvedFrames`; returns the shift below the item.
    func refineFrame(at index: Int, newHeight: CGFloat) -> CGFloat {
        guard var state = spanGridState else {
            return layoutProvider.refineFrame(&resolvedFrames, at: index, newHeight: newHeight)
        }
        let delta = state.placement.refine(&resolvedFrames, at: index, newHeight: newHeight)
        // Rebuild even when delta is 0: a non-tallest tile still moves its own bottom edge.
        // Clearing the stored state first keeps the arrays uniquely owned, so no copy.
        spanGridState = nil
        state.visibility.rebuild(frames: resolvedFrames)
        spanGridState = state
        return delta
    }
}
#endif
