// FeedScrollView+Shelves.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

extension FeedScrollView {

    /// Scroll-path half: hosts, positions and releases shelves for the mounted cells. Synchronous.
    func syncShelves(keep: Range<Int>) {
        let top = contentOffset.y
        shelves.sync(
            in: self, below: interactionOverlay, tables: tables, itemFrames: resolvedFrames,
            cells: visibleCells, fragments: { currentFragments(at: $0) }, keep: keep,
            viewportTop: top, viewportBottom: top + bounds.height,
            displayScale: max(1, traitCollection.displayScale))
    }

    /// Positions `HostingNode` views and their placeholders for the current viewport.
    func syncHostedViews(keep: Range<Int>) {
        let top = contentOffset.y
        hostedViews.sync(
            in: self, below: interactionOverlay, tables: tables, itemFrames: resolvedFrames,
            cells: visibleCells, fragments: { currentFragments(at: $0) }, keep: keep,
            viewportTop: top, viewportBottom: top + bounds.height)
        for host in shelves.hosts.values {
            let f = host.frame
            let fraction = f.height > 0 ? max(0, min(f.maxY, top + bounds.height) - max(f.minY, top)) / f.height : 0
            guard fraction != host.controller.outerVisibleFraction || fraction > 0 else { continue }
            host.controller.outerVisibleFraction = fraction
            host.controller.syncHostedViews()
        }
    }

    /// Boundary-event half: residency from the shelves in the prefetch window. Never per frame.
    func updateShelfResidency(keep: Range<Int>) {
        let top = contentOffset.y
        let changed = shelves.updateResidency(
            tables: tables, itemFrames: resolvedFrames, viewportTop: top,
            viewportBottom: top + bounds.height, lookahead: bounds.height / 2, warmItems: keep,
            workingRange: workingRange, feedWidth: layoutWidth(for: bounds.width),
            displayScale: max(1, traitCollection.displayScale))
        if changed { syncShelves(keep: keep) }
    }
}
#endif
