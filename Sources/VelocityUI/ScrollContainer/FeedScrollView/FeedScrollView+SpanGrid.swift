// FeedScrollView+SpanGrid.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

/// Kept next to `resolvedFrames` while the layout is a `SpanGridLayoutProvider`: the row table
/// for refines and the visibility arrays, built once per frame rebuild, never per scroll frame.
struct SpanGridState {
    var placement: SpanGridPlacement
    var visibility: SpanVisibilityIndex
}

extension FeedScrollView {

    // Every frame read/write below goes through these four, so a span grid and the existing
    // providers share one call shape; with no span grid they call the provider exactly as before.

    /// Places `layouts` and, for a span grid, rebuilds the row table and visibility arrays.
    func placeFrames(_ layouts: [ResolvedLayout], availableWidth: CGFloat) -> [CGRect] {
        guard let grid = layoutProvider as? SpanGridLayoutProvider else {
            spanGridState = nil
            return layoutProvider.frames(for: layouts, availableWidth: availableWidth)
        }
        let spans: [GridSpan] = spanForItem.map { span in
            layouts.indices.map { $0 < items.count ? span(items[$0]) : .one }
        } ?? []
        let placement = grid.placement(
            heights: layouts.map(\.totalFrame.height), spans: spans, availableWidth: availableWidth)
        spanGridState = SpanGridState(placement: placement, visibility: SpanVisibilityIndex(frames: placement.frames))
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
