// FeedScrollView+ItemAnimation.swift

#if canImport(UIKit)
import UIKit

/// Per-feed animation state, kept in one stored property of `FeedScrollView`.
struct ItemAnimationState {
    /// Set by `AsyncFeed` with each items assignment; read by the next items change.
    var next: TimeInterval?
    var plan: ItemAnimationPlan?
    /// Removed cells still fading out: out of `visibleCells` and out of the pool until done.
    var departing: [ObjectIdentifier: RenderCell] = [:]
    /// Cells retired by the current change; shifted by the anchor's offset change once known.
    var retiredThisChange: [RenderCell] = []
}

extension FeedScrollView {

    /// Everything on screen the change must preserve: the scroll anchor, and (when this change
    /// animates) where each nearby item was.
    func captureOnScreenState(for changeSet: ChangeSet) -> ScrollAnchor? {
        itemAnimation.plan = makeItemAnimationPlan(for: changeSet)
        itemAnimation.retiredThisChange.removeAll()
        return captureScrollAnchor(for: changeSet)
    }

    private func makeItemAnimationPlan(for changeSet: ChangeSet) -> ItemAnimationPlan? {
        guard let duration = itemAnimation.next, duration > 0, tailFollowMode == .off,
              !visibleCells.isEmpty, !UIAccessibility.isReduceMotionEnabled else { return nil }
        let top = contentOffset.y
        let window = visibleIndexRange(viewportTop: top - bounds.height, viewportBottom: top + 2 * bounds.height)
        var oldScreenY: [AnyHashable: CGFloat] = [:]
        for i in window where i < resolvedFrames.count && i < tables.count {
            oldScreenY[tables[i].itemID] = resolvedFrames[i].minY - top
        }
        return ItemAnimationPlan(duration: duration, oldScreenY: oldScreenY,
                                 removedIDs: Set(changeSet.removed.map(\.table.itemID)), oldOffsetY: top)
    }

    /// Drops a cell whose item left or changed identity. A removed item still on screen fades out
    /// first and only then goes back to the pool, so nothing can reuse it mid-fade.
    func retireCell(_ cell: RenderCell) {
        guard let plan = itemAnimation.plan, let id = cell.currentItemID, plan.removedIDs.contains(id),
              cell.layer.frame.maxY > contentOffset.y, cell.layer.frame.minY < contentOffset.y + bounds.height
        else {
            cell.layer.removeFromSuperlayer()
            returnToPool(cell)
            return
        }
        hostedViews.fadeOutViews(ofItemID: id, duration: plan.duration)
        itemAnimation.departing[ObjectIdentifier(cell)] = cell
        itemAnimation.retiredThisChange.append(cell)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { self?.finishDeparture(of: cell) }
        }
        cell.layer.opacity = 0
        cell.layer.add(Self.basicAnimation(keyPath: "opacity", from: 1, to: 0, duration: plan.duration),
                       forKey: "velocity.itemFadeOut")
        CATransaction.commit()
    }

    func finishDeparture(of cell: RenderCell) {
        guard itemAnimation.departing.removeValue(forKey: ObjectIdentifier(cell)) != nil else { return }
        cell.layer.removeAnimation(forKey: "velocity.itemFadeOut")
        cell.layer.opacity = 1
        cell.layer.removeFromSuperlayer()
        returnToPool(cell)
    }

    /// Runs after the layout pass that follows an items change, once every cell sits at its new frame.
    func applyPendingItemAnimation() {
        guard let plan = itemAnimation.plan else { return }
        itemAnimation.plan = nil
        // A retired cell keeps its old content position; follow the anchor so it stays put on screen.
        let offsetDelta = contentOffset.y - plan.oldOffsetY
        for cell in itemAnimation.retiredThisChange { cell.layer.position.y += offsetDelta }
        itemAnimation.retiredThisChange.removeAll()
        for (index, cell) in visibleCells where index < resolvedFrames.count {
            guard let id = cell.currentItemID else { continue }
            let frame = resolvedFrames[index]
            switch itemMove(oldScreenY: plan.oldScreenY[id], newScreenY: frame.minY - contentOffset.y,
                            height: frame.height, viewportHeight: bounds.height) {
            case .slide(let dy):
                let slide = Self.basicAnimation(keyPath: "position.y", from: dy, to: 0, duration: plan.duration)
                slide.isAdditive = true
                cell.layer.add(slide, forKey: "velocity.itemSlide")
                hostedViews.mirror(slide, forKey: "velocity.itemSlide", itemIndex: index)
            case .fadeIn:
                let fade = Self.basicAnimation(keyPath: "opacity", from: 0, to: 1, duration: plan.duration)
                cell.layer.add(fade, forKey: "velocity.itemFadeIn")
                hostedViews.mirror(fade, forKey: "velocity.itemFadeIn", itemIndex: index)
            case nil:
                continue
            }
        }
    }

    private static func basicAnimation(keyPath: String, from: CGFloat, to: CGFloat,
                                      duration: TimeInterval) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        return animation
    }
}
#endif
