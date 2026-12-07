// HorizontalLayoutProvider.swift

import CoreGraphics

/// Lays items out left-to-right at their measured widths with a fixed height. The axis-swapped
/// twin of `VerticalLayoutProvider`. In the `LayoutProvider` methods, `viewportTop`/`viewportBottom`
/// mean the left/right edge of the visible window.
public struct HorizontalLayoutProvider: LayoutProvider, Sendable {
    public let spacing: CGFloat
    public let height: CGFloat
    /// Fixed card width. When set, every card is measured at this width instead of the shelf width.
    public let cardWidth: CGFloat?

    public init(spacing: CGFloat = 8, height: CGFloat, cardWidth: CGFloat? = nil) {
        self.spacing = spacing
        self.height = height
        self.cardWidth = cardWidth
    }

    /// The fixed `cardWidth` when set, else `availableWidth`. Keep in lockstep with `frames(for:)`.
    public nonisolated func measureWidth(availableWidth: CGFloat) -> CGFloat {
        cardWidth ?? availableWidth
    }

    public nonisolated func frames(for layouts: [ResolvedLayout], availableWidth: CGFloat) -> [CGRect] {
        var result = [CGRect]()
        result.reserveCapacity(layouts.count)
        for layout in layouts { append(layout, to: &result) }
        return result
    }

    /// Places `layout` after the last frame. O(1); earlier frames are never read past the last one
    /// or modified.
    nonisolated func append(_ layout: ResolvedLayout, to frames: inout [CGRect]) {
        let x = frames.last.map { $0.maxX + spacing } ?? 0
        frames.append(CGRect(x: x, y: 0, width: layout.totalFrame.width, height: height))
    }

    public nonisolated func visibleIndexRange(
        in frames: [CGRect],
        viewportTop: CGFloat,
        viewportBottom: CGFloat
    ) -> Range<Int> {
        LayoutAxis.horizontal.visibleIndexRange(in: frames, start: viewportTop, end: viewportBottom)
    }

    /// Height is fixed, so the content height is `height` once there is at least one card.
    public nonisolated func contentHeight(for frames: [CGRect]) -> CGFloat {
        frames.isEmpty ? 0 : height
    }

    /// No-op: the cross-axis height is fixed, so there is nothing to refine and no Y shift. The
    /// protocol parameter is height-named; width changes go through `refineWidth`.
    public nonisolated func refineFrame(_ frames: inout [CGRect], at index: Int, newHeight: CGFloat) -> CGFloat {
        0
    }

    /// Sets the width at `index` and shifts every later card on X by the delta. Returns the signed
    /// X delta (positive = grew) for the caller to add to `contentSize.width`. Never touches y.
    @discardableResult
    nonisolated func refineWidth(_ frames: inout [CGRect], at index: Int, newWidth: CGFloat) -> CGFloat {
        guard index >= 0, index < frames.count else { return 0 }
        let delta = newWidth - frames[index].width
        guard delta != 0 else { return 0 }
        frames[index].size.width = newWidth
        for i in (index + 1)..<frames.count { frames[i].origin.x += delta }
        return delta
    }
}
