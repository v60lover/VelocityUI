// GIFActor+Stats.swift

#if canImport(UIKit)
import Foundation

/// A point-in-time reading of one feed's GIF pipeline, for HUDs and benchmarks.
@_spi(Diagnostics) public struct GIFActorStats: Sendable, Equatable {
    /// Decoded frame bytes held in every ring right now.
    public let residentBytes: Int
    /// Players open (one per mounted GIF fragment).
    public let playerCount: Int
    /// Network/file loads started; coalesced joins do not count.
    public let fetchCount: Int
    /// Frame decodes started; joins of a running decode do not count.
    public let decodeCount: Int
    public let memoryWarningCount: Int
    public let budget: GIFMemoryBudget
}

/// Running totals behind `GIFActorStats`.
struct GIFActorCounters {
    var fetches = 0
    var decodes = 0
    var memoryWarnings = 0
}

extension GIFActor {
    /// Cheap snapshot: sums ring sizes, no decoding or I/O.
    public func stats() -> GIFActorStats {
        GIFActorStats(
            residentBytes: residentBytes, playerCount: players.count, fetchCount: counters.fetches,
            decodeCount: counters.decodes, memoryWarningCount: counters.memoryWarnings, budget: budget)
    }
}
#endif
