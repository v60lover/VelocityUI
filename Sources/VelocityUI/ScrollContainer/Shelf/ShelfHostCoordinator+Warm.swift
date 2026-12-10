// ShelfHostCoordinator+Warm.swift

#if canImport(UIKit)
import CoreGraphics

extension ShelfController.Configuration {
    init(_ descriptor: ShelfDescriptor) {
        self.init(
            cardWidth: descriptor.cardWidth, height: descriptor.height, spacing: descriptor.spacing,
            warmAhead: descriptor.prefetchAhead, snap: descriptor.snap)
    }
}

/// The inner window a shelf warms: the same formula `ShelfController` uses for its first boundary,
/// so the host's first `onIndexBoundary` sees an identical `warmRange` and dedups.
enum ShelfWarmWindow {
    struct Window: Equatable {
        let leadingCard: Int
        let range: Range<Int>
    }

    /// Cards visible at `offsetX` in a `viewportWidth`-wide shelf, widened by `warmBehind` and
    /// `warmAhead`. `nil` for a shelf with no cards.
    static func window(
        cardCount: Int, configuration: ShelfController.Configuration, viewportWidth: CGFloat, offsetX: CGFloat
    ) -> Window? {
        guard cardCount > 0 else { return nil }
        let provider = HorizontalLayoutProvider(
            spacing: configuration.spacing, height: configuration.height, cardWidth: configuration.cardWidth)
        let width = provider.measureWidth(availableWidth: viewportWidth)
        let layout = ResolvedLayout(totalFrame: CGRect(x: 0, y: 0, width: width, height: configuration.height))
        let frames = provider.frames(for: Array(repeating: layout, count: cardCount), availableWidth: viewportWidth)
        let visible = LayoutAxis.horizontal.visibleIndexRange(in: frames, start: offsetX, end: offsetX + viewportWidth)
        let range = max(0, visible.lowerBound - configuration.warmBehind)
            ..< min(frames.count, visible.upperBound + configuration.warmAhead)
        let leading = LayoutAxis.horizontal.firstIndex(in: frames, maxEdgeGreaterThan: offsetX)
        return Window(leadingCard: leading, range: range)
    }
}

extension ShelfHostCoordinator {
    /// Warms a shelf that just became resident, before its host exists: one `onIndexBoundary` on
    /// the slot's own pipeline, starting at the saved offset. Boundary-event only; the ring entries
    /// and image requests are ready when `sync` later creates the host.
    func warm(
        _ slot: ShelfResidencySlot, descriptor: ShelfDescriptor, viewportWidth: CGFloat, displayScale: CGFloat
    ) {
        let configuration = ShelfController.Configuration(descriptor)
        guard let window = ShelfWarmWindow.window(
            cardCount: descriptor.cards.count, configuration: configuration, viewportWidth: viewportWidth,
            offsetX: slot.restoredOffsetX) else { return }
        let pipeline = slot.pipeline
        let ring = slot.workingRange
        let tables = descriptor.cards
        let width = HorizontalLayoutProvider(
            spacing: configuration.spacing, height: configuration.height, cardWidth: configuration.cardWidth)
            .measureWidth(availableWidth: viewportWidth)
        Task {
            await pipeline.onIndexBoundary(
                warmRange: window.range, leadingIndex: window.leadingCard, workingRange: ring, tables: tables,
                availableWidth: width, scale: displayScale)
        }
    }

    /// Width the shelf will be hosted at: its fragment in the outer ring entry when committed,
    /// else the full width of its cell, which in a grid is narrower than the feed.
    func warmViewportWidth(for ref: Ref, itemFrames: [CGRect], workingRange: WorkingRange, feedWidth: CGFloat) -> CGFloat {
        if let entry = workingRange.entry(at: ref.itemIndex) {
            for fragment in entry.fragments where fragment.id == ref.nodeIndex { return fragment.frame.width }
        }
        if ref.itemIndex < itemFrames.count, itemFrames[ref.itemIndex].width > 0 {
            return itemFrames[ref.itemIndex].width
        }
        return feedWidth
    }
}
#endif
