// VideoController+Freeze.swift

#if canImport(UIKit)
import AVFoundation

/// What is needed to rebuild the frame a slot is showing, off main.
struct FrozenFrameRequest: Sendable {
    let key: BlockKey
    let url: URL
    let time: CMTime
    let size: CGSize
    let scale: CGFloat
    let mode: VContentMode
    let radius: CGFloat
}

extension VideoController {
    /// Played time worth keeping; below this the first-frame poster is the same picture.
    static let minResumeSeconds = 0.05

    /// The frame `slot` shows now, or nil when it has not played yet (the poster already is it).
    func frozenFrameRequest(for slot: PlayerSlot) -> FrozenFrameRequest? {
        let bounds = slot.layer.bounds.size
        guard let key = slot.key, let entry = entries[key], let descriptor = entry.descriptor,
              let url = descriptor.url, let item = slot.player.currentItem,
              bounds.width > 0, bounds.height > 0, entry.pixelSize.width > 0 else { return nil }
        let time = item.currentTime()
        guard time.isNumeric, time.seconds >= Self.minResumeSeconds else { return nil }
        return FrozenFrameRequest(
            key: key, url: url, time: time, size: bounds, scale: entry.pixelSize.width / bounds.width,
            mode: VContentMode(rawValue: descriptor.contentMode) ?? .fit, radius: descriptor.cornerRadius)
    }

    /// Visible swap-out: pause, capture the frame off main, show it, then unbind. The player
    /// keeps showing the paused frame meanwhile, so the cell never shows anything else.
    func releaseHoldingFrame(_ slot: PlayerSlot) {
        guard let request = frozenFrameRequest(for: slot) else {
            unbind(slot)
            setNeedsCommit()
            return
        }
        pause(slot)
        let preparation = videoPreparation
        slot.freeze = Task { [weak self, weak slot] in
            let image = await preparation.frame(
                for: request.url, at: request.time, targetSize: request.size, scale: request.scale,
                contentMode: request.mode, cornerRadius: request.radius)
            guard !Task.isCancelled, let self, let slot, slot.key == request.key else { return }
            slot.freeze = nil
            if let image { self.entries[request.key]?.host?.showFrozenFrame(image) }
            self.unbind(slot)
            self.setNeedsCommit()
        }
    }

    /// Off-screen swap-out: the slot goes now; the frame lands on the host later, unless the
    /// video got a player again in the meantime.
    func releaseNow(_ slot: PlayerSlot) {
        pause(slot)
        let request = frozenFrameRequest(for: slot)
        unbind(slot)
        guard let request else { return }
        let preparation = videoPreparation
        Task { [weak self] in
            guard let image = await preparation.frame(
                for: request.url, at: request.time, targetSize: request.size, scale: request.scale,
                contentMode: request.mode, cornerRadius: request.radius),
                let self, let entry = self.entries[request.key], entry.slot == nil else { return }
            entry.host?.showFrozenFrame(image)
        }
    }
}
#endif
