// ShelfResidencyGate.swift

import CoreGraphics

/// Decides which shelves are resident, from the shelves inside the outer prefetch window.
/// Pure: evaluated at the existing outer boundary event, never per frame.
enum ShelfResidencyGate {
    struct Transition: Equatable {
        /// Shelves that entered the window, in window order (earlier wins when capacity is short).
        var entered: [BlockKey]
        var exited: [BlockKey]
        var isEmpty: Bool { entered.isEmpty && exited.isEmpty }
    }

    static func transition(resident: Set<BlockKey>, window: [BlockKey]) -> Transition {
        let windowSet = Set(window)
        return Transition(
            entered: window.filter { !resident.contains($0) },
            exited: resident.filter { !windowSet.contains($0) }
        )
    }

    /// Indices of outer shelf frames touching the viewport widened by `lookahead` on both sides.
    /// `shelfFrames` must be sorted by minY.
    nonisolated static func windowRange(
        shelfFrames: [CGRect], viewportTop: CGFloat, viewportBottom: CGFloat, lookahead: CGFloat
    ) -> Range<Int> {
        LayoutAxis.vertical.visibleIndexRange(
            in: shelfFrames, start: viewportTop - lookahead, end: viewportBottom + lookahead)
    }
}
