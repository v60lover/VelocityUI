// VideoController+Reveal.swift

#if canImport(UIKit)
import AVFoundation

extension VideoController {
    /// How long frames must flow before the poster hides. `isReadyForDisplay` alone fires about a
    /// frame before the video is on screen, which showed the host background for one frame.
    static let revealDelaySeconds = 0.05

    /// Watches playback on `slot` and hides the poster once the video has played past the delay.
    /// A paused player keeps the poster up: it shows the same picture.
    func startRevealObserver(on slot: PlayerSlot) {
        stopRevealObserver(on: slot)
        let interval = CMTime(value: 1, timescale: 60)
        slot.revealObserver = slot.player.addPeriodicTimeObserver(forInterval: interval, queue: .main) {
            [weak self, weak slot] time in
            MainActor.assumeIsolated {
                guard let self, let slot else { return }
                self.revealIfPresenting(slot, at: time)
            }
        }
    }

    func stopRevealObserver(on slot: PlayerSlot) {
        if let token = slot.revealObserver { slot.player.removeTimeObserver(token) }
        slot.revealObserver = nil
        slot.revealFrom = nil
    }

    private func revealIfPresenting(_ slot: PlayerSlot, at time: CMTime) {
        guard let key = slot.key, slot.layer.isReadyForDisplay,
              slot.player.timeControlStatus == .playing, time.isNumeric else { return }
        guard let from = slot.revealFrom, time >= from else {
            slot.revealFrom = time
            return
        }
        guard (time - from).seconds >= Self.revealDelaySeconds else { return }
        stopRevealObserver(on: slot)
        entries[key]?.host?.playerLayerDidBecomeReady(slot.layer)
    }
}
#endif
