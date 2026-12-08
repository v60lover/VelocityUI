// GIFPlaybackDriver+Tick.swift

#if canImport(UIKit)
import Foundation
import QuartzCore

/// The display-link side: one link per driver, running only while some GIF plays.
extension GIFPlaybackDriver {
    /// Advances every playing clock by the real time since the last tick. A step whose frame is
    /// here is taken at once (late ticks skip frames); otherwise the shown frame holds and time
    /// stops until the frame arrives.
    func tick() {
        let t = now()
        let elapsed = lastTick.map { t - $0 } ?? 0
        lastTick = t
        for entry in entries.values where isPlaying(entry) {
            guard let clock = entry.clock else { continue }
            if entry.pending == nil {
                let proposal = clock.proposal(after: elapsed)
                if proposal.index == clock.index || entry.frames[proposal.index] != nil {
                    entry.clock = proposal
                } else {
                    entry.pending = proposal
                }
            }
            showCurrent(entry)
        }
        updateLink()
    }

    /// Starts the link while any GIF plays, at a rate that fits the fastest one; pauses it otherwise.
    func updateLink() {
        var shortest = TimeInterval.infinity
        for entry in entries.values where isPlaying(entry) {
            shortest = min(shortest, entry.clock?.shortestDelay ?? .infinity)
        }
        let running = shortest.isFinite
        if !running { lastTick = nil }
        guard usesDisplayLink else { return }
        if running, link == nil { link = CommitLink { [weak self] in self?.tick() } }
        link?.setRunning(running)
        if running { link?.setFrameRateRange(Self.frameRateRange(shortestDelay: shortest)) }
    }

    /// Twice the fastest GIF's frame rate, so frame changes land within half a frame; 120 at most.
    nonisolated static func frameRateRange(shortestDelay: TimeInterval) -> CAFrameRateRange {
        let fps = Float(min(120, max(2, (2 / max(shortestDelay, 0.001)).rounded(.up))))
        return CAFrameRateRange(minimum: max(1, fps / 2), maximum: fps, preferred: fps)
    }
}
#endif
