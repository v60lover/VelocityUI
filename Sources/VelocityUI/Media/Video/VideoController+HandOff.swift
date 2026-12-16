// VideoController+HandOff.swift

#if canImport(UIKit)
import AVFoundation

/// A move that waits for its target video to register.
struct PendingVideoHandOff {
    let from: BlockKey
    let item: AnyHashable
}

extension VideoController {
    /// Moves the player of `key` to the video of `item` registered under another key: the same
    /// post shown by a second feed that shares this controller (a zoom from a grid into a
    /// vertical feed). The `AVPlayer` and its item move as they are, so playback continues
    /// without a seek and no extra slot is taken. When no such video is registered yet, the move
    /// waits for its `register`. No-op when `key` holds no player.
    func handOff(from key: BlockKey, toItem item: AnyHashable) {
        pendingHandOff = nil
        guard let source = entries[key], source.slot != nil else { return }
        if let target = entries.values.first(where: { $0.key != key && $0.key.itemID == item && $0.host != nil }) {
            move(from: source, to: target)
        } else {
            pendingHandOff = PendingVideoHandOff(from: key, item: item)
        }
    }

    /// Drops a move still waiting for its target.
    func cancelHandOff() {
        pendingHandOff = nil
    }

    /// Covered videos (a grid under a full-screen detail) count as invisible: they pause, keep
    /// their place in their player, never get a new one and are the first to give theirs up.
    /// Replaces the previous set; pass `[]` to uncover.
    func setCovered(_ keys: Set<BlockKey>) {
        guard keys != coveredKeys else { return }
        coveredKeys = keys
        setNeedsCommit()
    }

    /// What the policy treats as the entry's visibility.
    func effectiveVisibility(_ entry: VideoEntry) -> Double {
        isCovered(entry) ? 0 : entry.visibility
    }

    func isCovered(_ entry: VideoEntry) -> Bool {
        !coveredKeys.isEmpty && coveredKeys.contains(entry.key)
    }

    /// Completes a waiting move once its target registers. Called from `register`.
    func completeHandOff(to entry: VideoEntry) {
        guard let pending = pendingHandOff, entry.key != pending.from, entry.key.itemID == pending.item,
              let source = entries[pending.from], source.slot != nil else { return }
        pendingHandOff = nil
        move(from: source, to: entry)
    }

    private func move(from source: VideoEntry, to target: VideoEntry) {
        guard let slot = source.slot, slot.freeze == nil, let host = target.host else { return }
        if let own = target.slot { releaseNow(own) }
        source.host?.removePlayerLayer(slot.layer)
        source.slot = nil
        source.attachedAt = nil
        source.resumeTime = nil
        slot.key = target.key
        target.slot = slot
        target.resumeTime = nil
        if target.asset == nil, target.descriptor?.url == source.descriptor?.url { target.asset = source.asset }
        attachCounter += 1
        target.attachSeq = attachCounter
        target.attachedAt = now()
        if let descriptor = target.descriptor {
            slot.player.isMuted = descriptor.muted
            slot.layer.videoGravity = descriptor.contentMode == VContentMode.fill.rawValue ? .resizeAspectFill : .resizeAspect
            slot.layer.cornerRadius = descriptor.cornerRadius
            slot.layer.masksToBounds = descriptor.cornerRadius > 0
        }
        host.installPlayerLayer(slot.layer)
        // A playing layer already shows frames: hide the new host's poster at once.
        if slot.layer.isReadyForDisplay, slot.player.timeControlStatus == .playing {
            stopRevealObserver(on: slot)
            host.playerLayerDidBecomeReady(slot.layer)
        } else {
            startRevealObserver(on: slot)
        }
        setNeedsCommit()
    }
}
#endif
