// GIFPlaybackDriver+Frames.swift

#if canImport(UIKit)
import CoreGraphics
import Foundation
import QuartzCore

/// Fire-and-forget traffic with `GIFActor`. Every result is checked against the entry's
/// generation, so a reset or re-register makes older results harmless.
extension GIFPlaybackDriver {
    /// Frames the main side keeps ahead of the shown one.
    static let mainLookahead = 2

    func prepare(_ entry: GIFEntry) {
        guard let spec = entry.spec, let url = spec.url else { return }
        let key = entry.key
        let actor = gifActor
        let waitFor = pendingReleases[key]?.task
        let mode = VContentMode(rawValue: spec.contentMode) ?? .fit
        track(entry) { [weak self] generation in
            await waitFor?.value
            let info = await actor.prepare(
                key, url: url, targetSize: spec.size, contentMode: mode,
                cornerRadius: spec.cornerRadius, scale: spec.scale)
            self?.didPrepare(key, info: info, generation: generation)
        }
    }

    private func didPrepare(_ key: BlockKey, info: GIFInfo?, generation: Int) {
        guard let entry = entries[key], entry.generation == generation, let info else { return }
        entry.info = info
        entry.clock = GIFPlaybackClock(delays: info.delays, loopLimit: entry.loopLimit)
        setActorVisibility(entry)
        showCurrent(entry)
        updateLink()
    }

    func release(_ key: BlockKey) {
        let actor = gifActor
        let previous = pendingReleases[key]?.task
        let id = UUID()
        let task = Task { [weak self] in
            await previous?.value
            await actor.release(key)
            self?.releaseFinished(key, id: id)
        }
        pendingReleases[key] = (id, task)
        inFlight[id] = task
    }

    private func releaseFinished(_ key: BlockKey, id: UUID) {
        inFlight[id] = nil
        // Only the newest release for the key clears the slot.
        if pendingReleases[key]?.id == id { pendingReleases[key] = nil }
    }

    func setActorVisibility(_ entry: GIFEntry) {
        let actor = gifActor
        let key = entry.key
        let bucket = entry.bucket
        track(entry) { _ in await actor.setVisibility(bucket, for: key) }
    }

    /// Shows the frame the clock wants if it is here; otherwise asks for it. Also keeps the
    /// frames just ahead coming.
    func showCurrent(_ entry: GIFEntry) {
        guard entry.clock != nil else { return }
        if let pending = entry.pending, entry.frames[pending.index] != nil {
            entry.clock = pending
            entry.clock?.hold()
            entry.pending = nil
        }
        guard let clock = entry.clock else { return }
        if entry.shownIndex != clock.index, let image = entry.frames[clock.index], let host = entry.host {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            host.showGIFFrame(image)
            CATransaction.commit()
            entry.shownIndex = clock.index
        }
        if let target = entry.targetIndex { requestFrame(target, for: entry) }
        if isPlaying(entry) { requestAhead(entry) }
        pruneFrames(entry)
    }

    private func requestAhead(_ entry: GIFEntry) {
        guard let clock = entry.clock else { return }
        let n = clock.frameCount
        for step in 1...min(Self.mainLookahead, n - 1) { requestFrame((clock.index + step) % n, for: entry) }
        prefetchRing(entry, after: (clock.index + Self.mainLookahead) % n)
    }

    private func requestFrame(_ index: Int, for entry: GIFEntry) {
        guard entry.frames[index] == nil, !entry.requested.contains(index), !entry.failed.contains(index) else { return }
        entry.requested.insert(index)
        let actor = gifActor
        let key = entry.key
        track(entry) { [weak self] generation in
            let image = await actor.frame(at: index, for: key)
            self?.didReceive(image, index: index, key: key, generation: generation)
        }
    }

    private func didReceive(_ image: CGImage?, index: Int, key: BlockKey, generation: Int) {
        guard let entry = entries[key], entry.generation == generation else { return }
        entry.requested.remove(index)
        guard let image else {
            // A frame that fails to decode is not asked for again; the clock holds before it.
            entry.failed.insert(index)
            return
        }
        entry.frames[index] = image
        showCurrent(entry)
        updateLink()
    }

    /// Fills the actor ring ahead of the main side's window; one prefetch per entry at a time.
    private func prefetchRing(_ entry: GIFEntry, after index: Int) {
        guard !entry.prefetchRunning, let info = entry.info, info.ringCapacity > 1 else { return }
        entry.prefetchRunning = true
        let actor = gifActor
        let key = entry.key
        let count = info.ringCapacity - 1
        track(entry) { [weak self] generation in
            await actor.prefetch(after: index, count: count, for: key)
            guard let self, let entry = self.entries[key], entry.generation == generation else { return }
            entry.prefetchRunning = false
        }
    }

    /// Keeps the shown frame, the target and the frames just ahead; drops the rest.
    private func pruneFrames(_ entry: GIFEntry) {
        guard let clock = entry.clock, entry.frames.count > Self.mainLookahead + 1 else { return }
        let n = clock.frameCount
        let base = entry.shownIndex ?? clock.index
        let keep = Set((0...Self.mainLookahead + 1).map { (base + $0) % n } + [entry.targetIndex].compactMap { $0 })
        entry.frames = entry.frames.filter { keep.contains($0.key) }
    }

    /// Starts `body` as a tracked task of `entry`, handing it the entry's current generation.
    private func track(_ entry: GIFEntry, _ body: @escaping @MainActor (Int) async -> Void) {
        let id = UUID()
        let generation = entry.generation
        let task = Task { [weak self, weak entry] in
            await body(generation)
            self?.inFlight[id] = nil
            entry?.tasks[id] = nil
        }
        entry.tasks[id] = task
        inFlight[id] = task
    }
}
#endif
