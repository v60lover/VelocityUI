// ShelfController+Media.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

/// Where a shelf sits in its feed: its host frame and the feed's visible rect, both in feed
/// coordinates. Media fractions clip against both, so a half-hidden card reports its visible part.
struct ShelfMediaPlacement {
    var hostFrame: CGRect
    var feedViewport: CGRect
}

extension ShelfController {

    /// Called by the hosting feed on every sync pass.
    func updateMediaPlacement(_ placement: ShelfMediaPlacement) {
        mediaPlacement = placement
        reportMedia()
    }

    func rebuildMediaRefs() {
        mediaRefs.removeAll(keepingCapacity: true)
        for (index, table) in tables.enumerated() {
            mediaRefs.append(contentsOf: MediaFragmentRef.refs(in: table, itemIndex: index))
        }
    }

    /// Synchronous; only emits on mount, unmount or a bucket change. Skips when the shelf has no
    /// media, or is not hosted by a feed yet.
    func reportMedia() {
        guard let placement = mediaPlacement, !isTornDown else { return }
        if mediaRefs.isEmpty && mediaTracker.isEmpty { return }
        mediaTracker.beginPass()
        for ref in mediaRefs {
            guard visibleCells[ref.itemIndex] != nil, ref.itemIndex < frames.count,
                  let entry = slot.workingRange.entry(at: ref.itemIndex),
                  let local = entry.fragments.first(where: { $0.id == ref.nodeIndex })?.frame else {
                mediaTracker.keepIfTracked(ref.key)
                continue
            }
            let card = frames[ref.itemIndex]
            let frame = CGRect(
                x: placement.hostFrame.minX + card.minX + local.minX - offsetX,
                y: placement.hostFrame.minY + card.minY + local.minY,
                width: local.width, height: local.height)
            switch ref.kind {
            case .video:
                let shown = placement.hostFrame.intersection(placement.feedViewport)
                visibleCells[ref.itemIndex]?.syncVideoRegistration(
                    nodeIndex: ref.nodeIndex, key: ref.key, scale: displayScale,
                    distance: MediaVisibilityMath.distance(
                        of: frame, to: shown.isNull ? placement.feedViewport : shown))
            case .gif:
                visibleCells[ref.itemIndex]?.syncGIFRegistration(
                    nodeIndex: ref.nodeIndex, key: ref.key, scale: displayScale)
            case .live:
                visibleCells[ref.itemIndex]?.syncLiveRegistration(
                    nodeIndex: ref.nodeIndex, key: ref.key,
                    descriptor: tables[ref.itemIndex].liveDescriptor(at: ref.nodeIndex), scale: displayScale)
            }
            mediaTracker.report(
                ref.key, kind: ref.kind,
                fraction: MediaVisibilityMath.fraction(
                    of: frame, clippedTo: placement.hostFrame, placement.feedViewport))
        }
        mediaTracker.endPass()
    }
}
#endif
