// VideoController+Pool.swift

#if canImport(UIKit)
import AVFoundation
import QuartzCore

/// One reusable player and its layer. Bound to at most one key at a time.
@MainActor
final class PlayerSlot {
    let player = AVPlayer()
    /// Replaced on every attach: a reused layer keeps `isReadyForDisplay == true` from the
    /// previous item, which would hide the poster before the new item has a frame.
    private(set) var layer = PlayerSlot.makeLayer()
    var key: BlockKey?
    var isPlaying = false
    var statusObservation: NSKeyValueObservation?
    /// Periodic time observer that hides the poster once frames are flowing; nil once revealed.
    var revealObserver: Any?
    /// Item time when the layer was first seen ready and playing; the reveal waits past it.
    var revealFrom: CMTime?
    /// Swap-out in progress: the frame is being captured before the slot is unbound.
    var freeze: Task<Void, Never>?

    init() { player.isMuted = true }

    /// Fresh layer for the next attach. Call only while unbound.
    func renewLayer() { layer = Self.makeLayer() }

    private static func makeLayer() -> AVPlayerLayer {
        let layer = AVPlayerLayer()
        layer.actions = [
            "onOrderIn": NSNull(), "onOrderOut": NSNull(), "sublayers": NSNull(), "contents": NSNull(),
            "bounds": NSNull(), "position": NSNull(), "hidden": NSNull(), "opacity": NSNull(),
        ]
        return layer
    }

    var isFree: Bool { key == nil }
}

/// Drives `commit()` from a display link that runs only while work is pending.
@MainActor
final class CommitLink {
    private final class Target: NSObject {
        let tick: @MainActor () -> Void
        init(tick: @escaping @MainActor () -> Void) { self.tick = tick }
        @MainActor @objc func fire() { tick() }
    }

    // Only touched on main, except the invalidate in deinit once nothing else can reach us.
    nonisolated(unsafe) private var link: CADisplayLink?
    private let target: Target

    init(onTick: @escaping @MainActor () -> Void) { target = Target(tick: onTick) }

    func setRunning(_ running: Bool) {
        if running {
            if link == nil {
                let created = CADisplayLink(target: target, selector: #selector(Target.fire))
                created.add(to: .main, forMode: .common)
                link = created
            }
            link?.isPaused = false
        } else {
            link?.isPaused = true
        }
    }

    /// Asks for a tick rate; the link is created by `setRunning(true)` first.
    func setFrameRateRange(_ range: CAFrameRateRange) {
        guard link?.preferredFrameRateRange != range else { return }
        link?.preferredFrameRateRange = range
    }

    /// Whether the link exists and is ticking.
    var isRunning: Bool { link.map { !$0.isPaused } ?? false }

    deinit { link?.invalidate() }
}

extension VideoController {
    /// Binds a free (or new) slot to `entry`. Caller guarantees a slot is available.
    func attach(_ entry: VideoEntry, using slot: PlayerSlot) {
        guard let descriptor = entry.descriptor, let asset = entry.asset, let host = entry.host else { return }
        let item = AVPlayerItem(asset: asset)
        if entry.pixelSize.width > 0, entry.pixelSize.height > 0 {
            item.preferredMaximumResolution = entry.pixelSize
        }
        slot.renewLayer()
        slot.key = entry.key
        slot.isPlaying = false
        slot.player.isMuted = descriptor.muted
        slot.layer.videoGravity = descriptor.contentMode == VContentMode.fill.rawValue ? .resizeAspectFill : .resizeAspect
        slot.layer.cornerRadius = descriptor.cornerRadius
        slot.layer.masksToBounds = descriptor.cornerRadius > 0
        slot.player.replaceCurrentItem(with: item)
        if let resume = entry.resumeTime {
            slot.player.seek(to: resume, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        slot.layer.player = slot.player
        startRevealObserver(on: slot)
        slot.statusObservation = item.observe(\.status, options: [.new]) { [weak self, weak slot] item, _ in
            guard item.status == .failed else { return }
            let id = ObjectIdentifier(item)
            Task { @MainActor [weak self, weak slot] in
                guard let self, let slot else { return }
                self.itemDidFail(on: slot, itemID: id)
            }
        }
        attachCounter += 1
        entry.attachSeq = attachCounter
        entry.attachedAt = now()
        entry.slot = slot
        host.installPlayerLayer(slot.layer)
    }

    /// Pauses, empties and unbinds `slot`; the player stays in the pool for reuse.
    func unbind(_ slot: PlayerSlot) {
        slot.freeze?.cancel()
        slot.freeze = nil
        slot.statusObservation = nil
        stopRevealObserver(on: slot)
        if let key = slot.key, let entry = entries[key], let time = slot.player.currentItem?.currentTime(),
           time.isNumeric, time.seconds >= Self.minResumeSeconds {
            entry.resumeTime = time
        }
        slot.player.pause()
        slot.isPlaying = false
        slot.player.replaceCurrentItem(with: nil)
        slot.layer.player = nil
        if let key = slot.key, let entry = entries[key] {
            entry.slot = nil
            entry.attachedAt = nil
            if let host = entry.host { host.removePlayerLayer(slot.layer) } else { slot.layer.removeFromSuperlayer() }
        } else {
            slot.layer.removeFromSuperlayer()
        }
        slot.key = nil
    }

    /// The attached item failed: mark the entry, free the slot, and leave the poster showing.
    func itemDidFail(on slot: PlayerSlot, itemID: ObjectIdentifier) {
        guard let key = slot.key, let entry = entries[key],
              slot.player.currentItem.map(ObjectIdentifier.init) == itemID else { return }
        entry.failed = true
        unbind(slot)
        setNeedsCommit()
    }

    func play(_ slot: PlayerSlot) {
        slot.isPlaying = true
        slot.player.play()
    }

    func pause(_ slot: PlayerSlot) {
        slot.isPlaying = false
        slot.player.pause()
    }

    /// Slot to bind next: a free one, a new one under the cap, else nil (caller evicts).
    func freeSlot() -> PlayerSlot? {
        if let free = slots.first(where: \.isFree) { return free }
        guard slots.count < maxAttached else { return nil }
        let created = PlayerSlot()
        slots.append(created)
        return created
    }

    /// Drops the attached player and prepared state of an entry whose URL changed.
    func resetPlayback(of entry: VideoEntry) {
        entry.fetch?.cancel()
        entry.fetch = nil
        entry.asset = nil
        entry.failed = false
        if let slot = entry.slot { unbind(slot) }
    }

    /// Loop: seek to zero and keep playing. Non-looping items stay at the end.
    func itemDidPlayToEnd(_ id: ObjectIdentifier) {
        guard let slot = slots.first(where: { $0.player.currentItem.map(ObjectIdentifier.init) == id }),
              let key = slot.key, entries[key]?.descriptor?.loopEnabled == true else { return }
        slot.player.seek(to: .zero) { [weak self, weak slot] finished in
            guard finished else { return }
            MainActor.assumeIsolated {
                guard let self, let slot, slot.key == key else { return }
                self.loopRestartCount += 1
                if slot.isPlaying { slot.player.play() }
            }
        }
    }

    /// Memory warning: free every attached player that is not playing, and shrink the pool.
    func releaseIdlePlayers() {
        for slot in slots where !slot.isPlaying && !slot.isFree { unbind(slot) }
        slots.removeAll { $0.isFree }
        for entry in entries.values where !entry.isPlaying {
            entry.fetch?.cancel()
            entry.fetch = nil
            entry.asset = nil
        }
        setNeedsCommit()
    }
}
#endif
