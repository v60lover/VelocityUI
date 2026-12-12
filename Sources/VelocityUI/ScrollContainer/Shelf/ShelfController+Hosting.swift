// ShelfController+Hosting.swift

#if canImport(UIKit)
import UIKit

extension ShelfController {
    /// Hosted views of mounted cards live on the scroll surface, so they scroll and clip with the
    /// cards. Without a surface every slot shows its placeholder in the card layer. The budget is
    /// the environment's shared `HostedViewStore`, so shelves and the feed draw from one pool.
    func syncHostedViews() {
        guard !isTornDown, !frames.isEmpty else { return }
        let visible = LayoutAxis.horizontal.visibleIndexRange(
            in: frames, start: offsetX, end: offsetX + viewportWidth)
        hostedViews.sync(
            viewParent: outerVisibleFraction > 0 ? surface : nil, placeholderParent: contentLayer,
            placeholderBelow: nil, tables: tables, itemFrames: frames, cells: visibleCells,
            fragments: { [slot] in slot.workingRange.entry(at: $0)?.fragments }, keep: visible,
            viewport: CGRect(x: offsetX, y: 0, width: viewportWidth, height: configuration.height),
            fractionScale: outerVisibleFraction)
    }

    /// The hosted view under `point` in surface content space.
    func hostedView(atSurfacePoint point: CGPoint) -> (view: UIView, verticalScroll: HostedVerticalScroll)? {
        hostedViews.hostedView(at: point)
    }
}
#endif
