// VideoController+Policy.swift

#if canImport(UIKit)
import AVFoundation

extension BlockKey {
    /// Stable total order used as the last eviction/attach tie-break.
    func stableOrder(before other: BlockKey) -> Bool {
        if index != other.index { return index < other.index }
        let lhs = ("\(blockID?.rawValue as Any)", "\(itemID)", tileIndex ?? -1)
        let rhs = ("\(other.blockID?.rawValue as Any)", "\(other.itemID)", other.tileIndex ?? -1)
        return lhs < rhs
    }
}

extension VideoController {
    /// One commit step: start fetches, at most one attach (or swap), then play/pause. Called by the
    /// display link, or directly by tests.
    func commit() {
        let time = now()
        for entry in entries.values { startFetchIfNeeded(entry) }
        if !isBackgrounded {
            if let newcomer = attachCandidate(at: time) {
                attachOrSwap(newcomer, at: time)
            } else if let early = prerollCandidate(), let slot = freeSlot() {
                attach(early, using: slot)
            }
        }
        updatePlayback()
        needsCommit = hasPendingWork(at: time)
        commitLink?.setRunning(needsCommit)
    }

    private func dwellElapsed(_ entry: VideoEntry, at time: TimeInterval) -> Bool {
        guard let since = entry.aboveSince else { return false }
        return time - since >= configuration.attachDwell - 1e-9
    }

    func isAttachable(_ entry: VideoEntry) -> Bool {
        entry.slot == nil && entry.asset != nil && !entry.failed && entry.host != nil && entry.descriptor != nil
            && !isCovered(entry)
    }

    /// Highest visibility first, then stable key order.
    private func attachCandidate(at time: TimeInterval) -> VideoEntry? {
        entries.values.filter { isAttachable($0) && dwellElapsed($0, at: time) }
            .min { a, b in
                a.bucket != b.bucket ? a.bucket > b.bucket : a.key.stableOrder(before: b.key)
            }
    }

    /// A swap does not attach right away: the victim first freezes its frame, then frees the slot,
    /// and a later commit attaches the best candidate. One swap in flight at a time.
    private func attachOrSwap(_ newcomer: VideoEntry, at time: TimeInterval) {
        if let slot = freeSlot() {
            attach(newcomer, using: slot)
            return
        }
        guard !slots.contains(where: { $0.freeze != nil }) else { return }
        let evictable = entries.values.filter { $0.slot != nil && isEvictable($0, at: time) }
        // Covered videos give up their players first.
        let covered = evictable.filter { isCovered($0) }
        guard let victim = Self.evictionVictim(covered.isEmpty ? evictable : covered), let slot = victim.slot,
              newcomer.visibility - effectiveVisibility(victim) >= configuration.swapMargin - 1e-9 else { return }
        if let distance = victim.distance, distance > 0 {
            // Fully off screen (e.g. a preroll): hand the slot over now, freeze in the background.
            releaseNow(slot)
            attach(newcomer, using: slot)
        } else {
            releaseHoldingFrame(slot)
        }
    }

    /// Off-screen players always go. Otherwise a player stays for `minAttachHold` after attach,
    /// and while it plays at its autoplay threshold: without this, shelf scrolling ping-pongs slots.
    private func isEvictable(_ entry: VideoEntry, at time: TimeInterval) -> Bool {
        let visibility = effectiveVisibility(entry)
        if visibility < configuration.attachThreshold - 1e-9 { return true }
        if isHeld(entry, at: time) { return false }
        if entry.isPlaying, let threshold = entry.descriptor?.autoplayThreshold,
           visibility >= Double(threshold) - 1e-9 { return false }
        return true
    }

    private func isHeld(_ entry: VideoEntry, at time: TimeInterval) -> Bool {
        guard entry.slot != nil, let since = entry.attachedAt else { return false }
        return time - since < configuration.minAttachHold - 1e-9
    }

    /// Lowest visibility, then paused before playing, then older attach, then stable key order.
    static func evictionVictim(_ attached: [VideoEntry]) -> VideoEntry? {
        attached.min { a, b in
            if a.bucket != b.bucket { return a.bucket < b.bucket }
            if a.isPlaying != b.isPlaying { return !a.isPlaying }
            if a.attachSeq != b.attachSeq { return a.attachSeq < b.attachSeq }
            return a.key.stableOrder(before: b.key)
        }
    }

    /// Play at the node threshold, pause below threshold - hysteresis. A nil threshold is manual.
    private func updatePlayback() {
        let allowed = !isBackgrounded && signals.isAutoplayAllowed()
        for entry in entries.values {
            guard let slot = entry.slot, slot.freeze == nil, let threshold = entry.descriptor?.autoplayThreshold else { continue }
            let visibility = effectiveVisibility(entry)
            if slot.isPlaying {
                if !allowed || visibility < Double(threshold) - configuration.pauseHysteresis - 1e-9 { pause(slot) }
            } else if allowed, interactionCount == 0, visibility >= Double(threshold) - 1e-9 {
                play(slot)
            }
        }
    }

    private func startFetchIfNeeded(_ entry: VideoEntry) {
        guard entry.aboveSince != nil || entry.distance != nil, entry.asset == nil, entry.fetch == nil, !entry.failed,
              let url = entry.descriptor?.url else { return }
        let preparation = videoPreparation
        let key = entry.key
        entry.fetch = Task { [weak self] in
            let asset = await preparation.prepare(url: url)
            self?.fetchFinished(key: key, url: url, asset: asset)
        }
    }

    private func fetchFinished(key: BlockKey, url: URL, asset: AVURLAsset?) {
        guard !Task.isCancelled, let entry = entries[key], entry.descriptor?.url == url else { return }
        entry.fetch = nil
        if let asset { entry.asset = asset } else { entry.failed = true }
        setNeedsCommit()
    }

    /// Keep the display link alive only while a dwell is running or an attach could still happen.
    private func hasPendingWork(at time: TimeInterval) -> Bool {
        let slotAvailable = slots.contains(where: \.isFree) || slots.count < maxAttached
        let holdRunning = entries.values.contains { isHeld($0, at: time) }
        guard !isBackgrounded else { return false }
        if slotAvailable && prerollCandidate() != nil { return true }
        return entries.values.contains { entry in
            isAttachable(entry) && entry.aboveSince != nil
                && (!dwellElapsed(entry, at: time) || slotAvailable || holdRunning)
        }
    }
}
#endif
