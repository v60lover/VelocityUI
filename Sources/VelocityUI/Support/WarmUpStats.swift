// WarmUpStats.swift

import CoreGraphics
import os

/// How well `AsyncFeed.warmUp` paid off. Each warmed item is counted once, the first time it
/// mounts. Misses usually mean the feed was warmed at a different width than it mounted at.
public struct WarmUpStats: Sendable, Equatable {
    public var warmedItems = 0
    public var layoutHits = 0
    public var layoutMisses = 0
    /// Images, GIF first frames and video posters that were ready on the first frame.
    public var imageHits = 0
    public var imageMisses = 0

    public init() {}
}

/// Main-actor record of what `warmUp` warmed, settled as warmed items mount.
@MainActor
public final class WarmUpLedger {
    public private(set) var stats = WarmUpStats()
    private var pending: Set<AnyHashable> = []
    private var warmedWidth: CGFloat = 0
    private var loggedMiss = false

    public nonisolated init() {}

    var hasPending: Bool { !pending.isEmpty }

    func recordWarmUp(itemIDs: [AnyHashable], layoutWidth: CGFloat) {
        let fresh = itemIDs.filter { pending.insert($0).inserted }
        stats.warmedItems += fresh.count
        warmedWidth = layoutWidth
        loggedMiss = false
    }

    /// Settles `itemID` if it was warmed and not yet mounted. A layout miss leaves its images
    /// uncounted: no fragments exist yet to count.
    func noteMount(itemID: AnyHashable, layoutHit: Bool, imageHits: Int, imageMisses: Int, mountedWidth: CGFloat) {
        guard pending.remove(itemID) != nil else { return }
        if layoutHit {
            stats.layoutHits += 1
        } else {
            stats.layoutMisses += 1
            logMissOnce(mountedWidth: mountedWidth)
        }
        stats.imageHits += imageHits
        stats.imageMisses += imageMisses
    }

    private func logMissOnce(mountedWidth: CGFloat) {
        #if DEBUG
        guard !loggedMiss else { return }
        loggedMiss = true
        Logger(subsystem: "VelocityUI", category: "warmUp").warning(
            "warmUp miss: warmed at \(self.warmedWidth, privacy: .public)pt, mounted at \(mountedWidth, privacy: .public)pt")
        #endif
    }
}

#if canImport(UIKit)
extension RenderEnvironment {
    /// Hit/miss counts for `AsyncFeed.warmUp` on this environment's feeds.
    @MainActor
    public var warmUpStats: WarmUpStats { warmUpLedger.stats }
}
#endif
