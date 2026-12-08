// GIFPlaybackClock.swift

#if canImport(UIKit)
import Foundation

/// One player's playback position. Pure value: the driver feeds it elapsed time and decides,
/// from frame residency, whether to commit the step it proposes.
struct GIFPlaybackClock: Equatable {
    let delays: [TimeInterval]
    /// Total plays; 0 = forever.
    let loopLimit: Int
    private(set) var index = 0
    /// Time spent on `index` so far.
    private(set) var accumulator: TimeInterval = 0
    /// Completed passes through the last frame.
    private(set) var playsDone = 0
    /// Loop limit reached; the clock stays on the last frame.
    private(set) var isFinished = false

    /// Longest stall one tick may account for, so a long hitch does not spin through many loops.
    static let maxElapsed: TimeInterval = 1

    init(delays: [TimeInterval], loopLimit: Int) {
        precondition(!delays.isEmpty, "GIFPlaybackClock: no frames")
        self.delays = delays
        self.loopLimit = max(0, loopLimit)
    }

    var frameCount: Int { delays.count }

    /// Where the clock would be after `elapsed` more seconds, skipping frames when late.
    func proposal(after elapsed: TimeInterval) -> GIFPlaybackClock {
        guard frameCount > 1, !isFinished else { return self }
        var next = self
        next.accumulator += min(max(elapsed, 0), Self.maxElapsed)
        while next.accumulator >= next.delays[next.index] {
            let following = (next.index + 1) % frameCount
            if following == 0, loopLimit > 0, next.playsDone + 1 >= loopLimit {
                next.isFinished = true
                next.accumulator = 0
                break
            }
            next.accumulator -= next.delays[next.index]
            if following == 0 { next.playsDone += 1 }
            next.index = following
        }
        return next
    }

    /// Time stops: the clock waits on its current index with no carried-over time.
    mutating func hold() { accumulator = 0 }

    /// Back to frame 0, nothing played (Reduce Motion, restart).
    mutating func reset() {
        index = 0
        accumulator = 0
        playsDone = 0
        isFinished = false
    }

    /// Shortest delay; drives the display link's frame rate.
    var shortestDelay: TimeInterval { delays.min() ?? 0.1 }
}
#endif
