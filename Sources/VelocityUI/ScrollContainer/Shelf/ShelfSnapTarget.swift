// ShelfSnapTarget.swift

import CoreGraphics

/// Pure rest-offset math for a shelf's snap modes, called from `scrollViewWillEndDragging`.
enum ShelfSnapTarget {
    /// Release speed (pt/ms, UIKit units) below which the shelf snaps to the nearest stop.
    static let flickThreshold: CGFloat = 0.2

    /// Distance between snap stops. `.paging` uses the largest whole number of cards that fit the
    /// viewport, so a page never cuts a card in half.
    nonisolated static func stride(
        mode: ShelfSnap, cardWidth: CGFloat, spacing: CGFloat, viewportWidth: CGFloat
    ) -> CGFloat? {
        let pitch = cardWidth + spacing
        guard pitch > 0 else { return nil }
        switch mode {
        case .continuous: return nil
        case .leadingBoundary: return pitch
        case .paging:
            let cards = max(1, ((viewportWidth + spacing) / pitch).rounded(.down))
            return cards * pitch
        }
    }

    /// Rest offset for a drag release. A flick always moves at least one stop in its direction;
    /// a slow release goes to the nearest stop.
    /// `.paging` moves at most one page per release, whatever the projection. Clamped to `0...maxOffset`, so the last stop may
    /// be the unaligned end of the content. `.continuous` returns `proposed` untouched.
    nonisolated static func target(
        proposed: CGFloat, current: CGFloat, velocityX: CGFloat,
        mode: ShelfSnap, cardWidth: CGFloat, spacing: CGFloat,
        viewportWidth: CGFloat, maxOffset: CGFloat
    ) -> CGFloat {
        guard let stride = stride(mode: mode, cardWidth: cardWidth, spacing: spacing, viewportWidth: viewportWidth)
        else { return proposed }
        var index = (proposed / stride).rounded()
        if mode == .paging {
            // One page per release: relative to the page boundaries around where the drag ended.
            let lower = (current / stride).rounded(.down), upper = (current / stride).rounded(.up)
            if velocityX > flickThreshold { index = lower + 1 }
            else if velocityX < -flickThreshold { index = upper - 1 }
            else { index = min(max(index, lower), upper) }
        } else if velocityX > flickThreshold {
            index = max(index, (current / stride).rounded(.down) + 1)
        } else if velocityX < -flickThreshold {
            index = min(index, (current / stride).rounded(.up) - 1)
        }
        return min(max(index * stride, 0), max(maxOffset, 0))
    }
}
