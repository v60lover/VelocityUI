// FeedScrollView+ZoomSource.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

extension FeedScrollView {

    /// Moves the binding from the old source to the new one and re-applies the new source's
    /// hidden set to the mounted cells.
    func zoomSourceDidChange(from old: FeedZoomSource<Item.ID>?) {
        guard old !== zoomSource else { return }
        old?.detach(owner: ObjectIdentifier(self))
        zoomSource?.attach(FeedZoomBinding(
            owner: ObjectIdentifier(self),
            frame: { [weak self] id in self?.zoomFrame(of: id) },
            snapshot: { [weak self] id in self?.zoomSnapshot(of: id) },
            reveal: { [weak self] id in self?.zoomReveal(id) },
            applyHidden: { [weak self] id in self?.applyZoomHidden(for: id) },
            heroFrame: { [weak self] id in self?.zoomHeroFrame(of: id) },
            scrollToTop: { [weak self] id in self?.zoomScrollToTop(id) },
            mostVisible: { [weak self] in self?.zoomMostVisibleID() },
            videoKey: { [weak self] id in self?.zoomVideoKey(of: id) },
            mountedVideoKeys: { [weak self] in
                Set(self?.visibleCells.values.flatMap(\.zoomVideoKeys) ?? [])
            },
            videoController: { [weak self] in self?.environment.videoController }
        ))
        withoutLayerActions {
            for (index, cell) in visibleCells { cell.layer.isHidden = isZoomHidden(at: index) }
        }
    }

    /// Read on every mount, so it returns before touching `items` when no source is set.
    func isZoomHidden(at index: Int) -> Bool {
        guard let zoomSource, index < items.count else { return false }
        return zoomSource.isHidden(items[index].id)
    }

    /// Called at every mount and re-attach. Pooled cells carry the flag from their last item, so
    /// it is written whenever it differs; with no source set this is one nil check.
    func syncZoomHidden(_ cell: RenderCell, at index: Int) {
        let hide = isZoomHidden(at: index)
        if cell.layer.isHidden != hide {
            withoutLayerActions { cell.layer.isHidden = hide }
        }
    }

    /// Linear in the item count: runs once per transition step, never on the scroll path. A
    /// pending items burst is drained first so the index matches `resolvedFrames`.
    private func zoomIndex(of id: Item.ID) -> Int? {
        if _pendingItemsDiffBase != nil { layoutIfNeeded() }
        guard let index = items.firstIndex(where: { $0.id == id }),
              index < resolvedFrames.count else { return nil }
        return index
    }

    private func zoomFrame(of id: Item.ID) -> CGRect? {
        guard window != nil, let index = zoomIndex(of: id) else { return nil }
        let frame = visibleCells[index]?.layer.frame ?? resolvedFrames[index]
        guard frame.intersects(bounds) else { return nil }
        return convert(frame, to: nil)
    }

    private func zoomSnapshot(of id: Item.ID) -> CGImage? {
        guard let index = zoomIndex(of: id), let cell = visibleCells[index],
              let entry = workingRange.entry(at: index) else { return nil }
        return cell.zoomSnapshot(fragments: entry.fragments)
    }

    private func zoomHeroFrame(of id: Item.ID) -> CGRect? {
        guard let cellFrame = zoomFrame(of: id) else { return nil }
        guard let index = zoomIndex(of: id), let cell = visibleCells[index], let entry = workingRange.entry(at: index),
              let media = cell.zoomHeroLayer(fragments: entry.fragments) else { return cellFrame }
        return convert(media.convert(media.bounds, to: layer), to: nil)
    }

    private func zoomVideoKey(of id: Item.ID) -> BlockKey? {
        guard let index = zoomIndex(of: id) else { return nil }
        return visibleCells[index]?.zoomVideoKey()
    }

    private func zoomScrollToTop(_ id: Item.ID) {
        guard let index = zoomIndex(of: id) else { return }
        let inset = adjustedContentInset
        let minY = -inset.top
        let maxY = max(minY, contentSize.height - bounds.height + inset.bottom)
        let target = min(max(resolvedFrames[index].minY - inset.top, minY), maxY)
        if abs(contentOffset.y - target) > 0.5 {
            setContentOffset(CGPoint(x: contentOffset.x, y: target), animated: false)
        }
        layoutIfNeeded()
    }

    private func zoomMostVisibleID() -> Item.ID? {
        let visible = bounds.inset(by: adjustedContentInset)
        var best: (area: CGFloat, index: Int)?
        for index in visibleCells.keys where index < resolvedFrames.count && index < items.count {
            let overlap = resolvedFrames[index].intersection(visible)
            guard !overlap.isNull else { continue }
            let area = overlap.width * overlap.height
            // Ties go to the earlier item, so the answer does not depend on dictionary order.
            if best.map({ area > $0.area || (area == $0.area && index < $0.index) }) ?? true {
                best = (area, index)
            }
        }
        return best.map { items[$0.index].id }
    }

    private func zoomReveal(_ id: Item.ID) {
        guard let index = zoomIndex(of: id) else { return }
        let frame = resolvedFrames[index]
        let inset = adjustedContentInset
        let visibleTop = contentOffset.y + inset.top
        let visibleBottom = contentOffset.y + bounds.height - inset.bottom
        let target: CGFloat
        if frame.minY < visibleTop || frame.height > visibleBottom - visibleTop {
            target = frame.minY - inset.top
        } else if frame.maxY > visibleBottom {
            target = frame.maxY - bounds.height + inset.bottom
        } else {
            return
        }
        let minY = -inset.top
        let maxY = max(minY, contentSize.height - bounds.height + inset.bottom)
        setContentOffset(CGPoint(x: contentOffset.x, y: min(max(target, minY), maxY)), animated: false)
        layoutIfNeeded()
    }

    private func applyZoomHidden(for id: Item.ID) {
        guard let index = zoomIndex(of: id), let cell = visibleCells[index] else { return }
        withoutLayerActions { cell.layer.isHidden = isZoomHidden(at: index) }
    }

    /// `isHidden` is implicitly animated on a hosted sublayer; a fade would show the cell and
    /// the zoom card at once.
    func withoutLayerActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}
#endif
