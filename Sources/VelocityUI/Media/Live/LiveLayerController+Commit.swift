// LiveLayerController+Commit.swift

#if canImport(UIKit)
import QuartzCore

extension LiveLayerController {
    /// One commit step: end finished or hidden plays, remove one detached layer, mount one layer.
    /// Called by the display link, or directly by tests.
    func commit() {
        let time = now()
        for entry in entries.values where entry.layer != nil && !shouldStayLive(entry, at: time) {
            release(entry)
        }
        if !teardownQueue.isEmpty {
            teardownQueue.removeFirst().removeFromSuperlayer()
        }
        if !isBackgrounded, let candidate = mountCandidate() {
            if liveCount >= maxLive, candidate.wantsPlay, let victim = loopVictim() {
                release(victim)
            }
            if liveCount < maxLive { mount(candidate, at: time) }
        }
        commitLink?.setRunning(hasPendingWork())
    }

    var liveCount: Int { entries.values.reduce(0) { $1.layer == nil ? $0 : $0 + 1 } }

    private func shouldStayLive(_ entry: LiveEntry, at time: TimeInterval) -> Bool {
        guard !isBackgrounded, entry.isMounted, entry.bucket > 0, entry.descriptor != nil else { return false }
        if let end = entry.playUntil { return time < end }
        return entry.isLoop
    }

    private func isCandidate(_ entry: LiveEntry) -> Bool {
        entry.layer == nil && entry.isMounted && entry.bucket > 0 && entry.host != nil
            && entry.descriptor != nil && (entry.wantsPlay || entry.isLoop)
    }

    /// A pending `.once` first (it answers a tap), then the most visible, then stable key order.
    private func mountCandidate() -> LiveEntry? {
        entries.values.filter(isCandidate).min { a, b in
            if a.wantsPlay != b.wantsPlay { return a.wantsPlay }
            if a.bucket != b.bucket { return a.bucket > b.bucket }
            return a.key.stableOrder(before: b.key)
        }
    }

    /// The least visible live loop; a playing `.once` is never cut short.
    private func loopVictim() -> LiveEntry? {
        entries.values.filter { $0.layer != nil && $0.isLoop }.min { a, b in
            a.bucket != b.bucket ? a.bucket < b.bucket : b.key.stableOrder(before: a.key)
        }
    }

    private func mount(_ entry: LiveEntry, at time: TimeInterval) {
        guard let descriptor = entry.descriptor, let host = entry.host else { return }
        let layer = descriptor.content.makeLayer(size: descriptor.size)
        mountCount += 1
        layer.frame = CGRect(origin: .zero, size: descriptor.size)
        switch descriptor.playback {
        case .once:
            entry.playUntil = time + descriptor.content.duration
        case .loop:
            // Shifting the root's local time continues the cycle from the wall-clock phase.
            layer.timeOffset = store.loopPhase(entry.key, duration: descriptor.content.duration, now: time)
        }
        entry.wantsPlay = false
        entry.layer = layer
        host.installLiveLayer(layer)
    }

    private func hasPendingWork() -> Bool {
        if !teardownQueue.isEmpty { return true }
        for entry in entries.values {
            if entry.playUntil != nil { return true }
            if !isBackgrounded, isCandidate(entry), liveCount < maxLive || (entry.wantsPlay && loopVictim() != nil) {
                return true
            }
        }
        return false
    }
}
#endif
