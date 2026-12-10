// FeedScrollView+MediaVisibility.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

extension FeedScrollView {

    /// Synchronous scroll-path report of how much of each mounted `.gif` / `.video` / `.live` fragment is
    /// on screen. Does nothing when the feed has no such fragment and nothing is tracked.
    func reportMediaVisibility(keep: Range<Int>, viewportTop: CGFloat) {
        rebuildMediaRefsIfNeeded()
        if mediaRefs.isEmpty && mediaTracker.isEmpty { return }
        let viewport = CGRect(x: bounds.minX, y: viewportTop, width: bounds.width, height: bounds.height)
        mediaTracker.beginPass()
        let scale = max(1, traitCollection.displayScale)
        var i = firstMediaRef(atOrAfter: keep.lowerBound)
        while i < mediaRefs.count, mediaRefs[i].itemIndex < keep.upperBound {
            let ref = mediaRefs[i]
            i += 1
            guard visibleCells[ref.itemIndex] != nil, ref.itemIndex < resolvedFrames.count,
                  let entry = workingRange.entry(at: ref.itemIndex),
                  let local = fragmentFrame(ofNode: ref.nodeIndex, in: entry.fragments) else {
                mediaTracker.keepIfTracked(ref.key)
                continue
            }
            let origin = resolvedFrames[ref.itemIndex].origin
            let frame = local.offsetBy(dx: origin.x, dy: origin.y)
            switch ref.kind {
            case .video:
                visibleCells[ref.itemIndex]?.syncVideoRegistration(
                    nodeIndex: ref.nodeIndex, key: ref.key, scale: scale,
                    distance: MediaVisibilityMath.distance(of: frame, to: viewport))
            case .gif:
                visibleCells[ref.itemIndex]?.syncGIFRegistration(nodeIndex: ref.nodeIndex, key: ref.key, scale: scale)
            case .live:
                visibleCells[ref.itemIndex]?.syncLiveRegistration(
                    nodeIndex: ref.nodeIndex, key: ref.key,
                    descriptor: tables[ref.itemIndex].liveDescriptor(at: ref.nodeIndex), scale: scale)
            }
            mediaTracker.report(
                ref.key, kind: ref.kind, fraction: MediaVisibilityMath.fraction(of: frame, clippedTo: viewport))
        }
        mediaTracker.endPass()
    }

    private func rebuildMediaRefsIfNeeded() {
        guard mediaRefsDirty else { return }
        mediaRefsDirty = false
        mediaRefs.removeAll(keepingCapacity: true)
        for (index, table) in tables.enumerated() {
            mediaRefs.append(contentsOf: MediaFragmentRef.refs(in: table, itemIndex: index))
        }
    }

    private func firstMediaRef(atOrAfter itemIndex: Int) -> Int {
        var lo = 0, hi = mediaRefs.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if mediaRefs[mid].itemIndex < itemIndex { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    private func fragmentFrame(ofNode nodeIndex: Int, in fragments: [Fragment]) -> CGRect? {
        for fragment in fragments where fragment.id == nodeIndex { return fragment.frame }
        return nil
    }
}
#endif
