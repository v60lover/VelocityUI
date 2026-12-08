// VideoController+Preroll.swift

#if canImport(UIKit)
import CoreGraphics

extension VideoController {
    /// Gap in points between a registered video and the visible area, from the scroll container's
    /// visibility pass. An off-screen video with a distance is prepared and may get a free player.
    func updateDistance(key: BlockKey, distance: CGFloat) {
        guard let entry = entries[key], entry.distance != distance else { return }
        let wasUnknown = entry.distance == nil
        entry.distance = distance
        guard entry.slot == nil, entry.host != nil else { return }
        let slotAvailable = slots.contains(where: \.isFree) || slots.count < maxAttached
        if wasUnknown || slotAvailable { setNeedsCommit() }
    }

    /// Nearest off-screen video that is ready to attach. Only ever fills a free slot: a preroll
    /// never evicts, and it is the first thing a visible newcomer evicts.
    func prerollCandidate() -> VideoEntry? {
        entries.values
            .filter { entry in
                isAttachable(entry) && entry.distance != nil
                    && entry.visibility < configuration.attachThreshold - 1e-9
            }
            .min { a, b in
                let da = a.distance ?? .infinity, db = b.distance ?? .infinity
                return da != db ? da < db : a.key.stableOrder(before: b.key)
            }
    }
}
#endif
