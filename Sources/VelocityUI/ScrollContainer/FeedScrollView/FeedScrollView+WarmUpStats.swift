// FeedScrollView+WarmUpStats.swift

#if canImport(UIKit)
import UIKit

extension FeedScrollView {
    /// Settles a warmed item on its first mount. `fragments` is nil when it mounted as a placeholder.
    func noteWarmUpMount(itemID: AnyHashable, fragments: [Fragment]?, syncMap: [Int: CGImage]) {
        let ledger = environment.warmUpLedger
        guard ledger.hasPending else { return }
        var hits = 0
        var misses = 0
        for fragment in fragments ?? [] {
            switch fragment.content {
            case .image, .gif, .video:
                if syncMap[fragment.id] != nil { hits += 1 } else { misses += 1 }
            default:
                continue
            }
        }
        ledger.noteMount(
            itemID: itemID, layoutHit: fragments != nil, imageHits: hits, imageMisses: misses,
            mountedWidth: containerWidth)
    }
}
#endif
