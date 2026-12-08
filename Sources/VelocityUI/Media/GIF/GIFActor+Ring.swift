// GIFActor+Ring.swift

#if canImport(UIKit)
import CoreGraphics
import Foundation

/// One player's decoder state: its own source and its own bounded frame ring (doc F8).
/// Owned and mutated only by `GIFActor`; never crosses an isolation boundary.
final class GIFPlayer {
    struct InFlightDecode {
        let task: Task<CGImage?, Never>
        let id: UUID
        var priority: DecodePriority
    }

    let spec: GIFFrameSpec
    let source: GIFFrameSource
    let info: GIFInfo
    let frameBytes: Int
    /// The frame on screen; eviction keeps the frames nearest ahead of it.
    var current = 0
    /// Visibility bucket `0...10` from the driver; 0 means paused (keeps only the current frame).
    var bucket = 10
    /// At most `ringCapacity` entries, enforced by `GIFActor.trim` after every insert.
    var frames: [Int: CGImage] = [:]
    var decodes: [Int: InFlightDecode] = [:]

    init(spec: GIFFrameSpec, source: GIFFrameSource, info: GIFInfo) {
        self.spec = spec
        self.source = source
        self.info = info
        self.frameBytes = spec.frameBytes
    }

    /// Frames ahead of `current`, wrapping: 0 for `current`, `frameCount - 1` for the one before it.
    func forwardDistance(_ index: Int) -> Int {
        (index - current + info.frameCount) % info.frameCount
    }
}

/// Memory-warning state (doc 4.3 rule 5).
struct GIFPressureState {
    static let coolDown: TimeInterval = 5
    static let lockAfterWarnings = 3

    var warnings = 0
    var refillAt: TimeInterval = -.infinity

    var isLocked: Bool { warnings >= Self.lockAfterWarnings }
}

extension GIFActor {
    /// Ring size right now: 1 while paused, cooling down after a memory warning, or locked
    /// after the third warning; otherwise the player's budgeted capacity.
    func effectiveCapacity(_ player: GIFPlayer) -> Int {
        if player.bucket == 0 || pressure.isLocked || now() < pressure.refillAt { return 1 }
        return player.info.ringCapacity
    }

    var residentBytes: Int {
        players.values.reduce(0) { $0 + $1.frames.count * $1.frameBytes }
    }

    /// Stores a decoded frame, then shrinks this ring and, if needed, the others under the feed ceiling.
    func insert(_ image: CGImage, at index: Int, into player: GIFPlayer) {
        player.frames[index] = image
        trim(player, to: effectiveCapacity(player))
        enforceFeedCeiling(requester: player)
    }

    /// Evicts the frames farthest ahead of `current` until at most `capacity` remain.
    func trim(_ player: GIFPlayer, to capacity: Int) {
        let keep = max(capacity, 1)
        guard player.frames.count > keep else { return }
        let ordered = player.frames.keys.sorted { player.forwardDistance($0) < player.forwardDistance($1) }
        for index in ordered.dropFirst(keep) { player.frames[index] = nil }
    }

    /// Over the feed ceiling, the least visible other players drop to 1 frame first, then the requester
    /// shrinks. One frame per player is the floor, so a player never goes blank.
    func enforceFeedCeiling(requester: GIFPlayer) {
        var total = residentBytes
        guard total > budget.feedCeilingBytes else { return }
        let victims = players.values
            .filter { $0 !== requester && $0.frames.count > 1 }
            .sorted { ($0.bucket, -$0.frames.count) < ($1.bucket, -$1.frames.count) }
        for victim in victims where total > budget.feedCeilingBytes {
            total -= (victim.frames.count - 1) * victim.frameBytes
            trim(victim, to: 1)
        }
        while total > budget.feedCeilingBytes, requester.frames.count > 1 {
            trim(requester, to: requester.frames.count - 1)
            total -= requester.frameBytes
        }
    }

    /// Whether frame `index` belongs in `player`'s window ahead of `current` and still fits the feed
    /// ceiling. A full ring evicts its farthest frame on insert, so it adds no bytes.
    func hasRoom(for player: GIFPlayer, index: Int) -> Bool {
        let capacity = effectiveCapacity(player)
        guard player.forwardDistance(index) < capacity else { return false }
        let growth = player.frames.count < capacity ? player.frameBytes : 0
        return residentBytes + growth <= budget.feedCeilingBytes
    }
}
#endif
