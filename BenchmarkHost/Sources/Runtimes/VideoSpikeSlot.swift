// VideoSpikeSlot.swift

import AVFoundation
import QuartzCore
import UIKit

/// One AVPlayer + AVPlayerLayer + poster layer for the ns55.1 video spike. Not library code.
@MainActor
final class VideoSpikeSlot {
    let name: String
    let player = AVPlayer()
    let playerLayer: AVPlayerLayer
    let poster = CALayer()
    private(set) var attachTime: CFTimeInterval = 0
    private(set) var readyAt: CFTimeInterval?
    private var observations: [NSKeyValueObservation] = []
    private var endObserver: NSObjectProtocol?
    private var output: AVPlayerItemVideoOutput?
    private var pendingEnd: CFTimeInterval?
    private var seekDoneAt: CFTimeInterval?
    private let log: @MainActor (String) -> Void
    var onReady: (@MainActor (CFTimeInterval) -> Void)?

    init(name: String, frame: CGRect, parent: CALayer, withPoster: Bool, log: @escaping @MainActor (String) -> Void) {
        self.name = name
        self.log = log
        playerLayer = AVPlayerLayer(player: player)
        playerLayer.frame = frame
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.backgroundColor = UIColor.black.cgColor
        parent.addSublayer(playerLayer)
        if withPoster {
            poster.frame = frame
            poster.backgroundColor = UIColor.systemOrange.cgColor
            parent.addSublayer(poster)
        }
        player.isMuted = true
    }

    func setCorners(_ on: Bool) {
        for l in [playerLayer, poster] {
            l.cornerRadius = on ? 16 : 0
            l.masksToBounds = on
        }
    }

    func attach(_ item: AVPlayerItem, play: Bool) {
        attachTime = CACurrentMediaTime()
        readyAt = nil
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        observations.append(item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let s = item.status.rawValue
            let e = item.error.map { "\($0)" } ?? "none"
            Task { @MainActor in self?.log("\(self?.name ?? "?") item.status=\(s) error=\(e)") }
        })
        observations.append(player.observe(\.status, options: [.new]) { [weak self] p, _ in
            let s = p.status.rawValue
            let e = p.error.map { "\($0)" } ?? "none"
            Task { @MainActor in self?.log("\(self?.name ?? "?") player.status=\(s) error=\(e)") }
        })
        observations.append(playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] l, _ in
            guard l.isReadyForDisplay else { return }
            let now = CACurrentMediaTime()
            Task { @MainActor in self?.markReady(at: now) }
        })
        player.replaceCurrentItem(with: item)
        if play { player.play() }
    }

    private func markReady(at t: CFTimeInterval) {
        guard readyAt == nil else { return }
        readyAt = t
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        poster.opacity = 0
        CATransaction.commit()
        let ms = (t - attachTime) * 1000
        log(String(format: "%@ isReadyForDisplay after %.0f ms", name, ms))
        onReady?(ms)
    }

    func enableLoop(measure: Bool) {
        guard let item = player.currentItem else { return }
        if measure {
            let out = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
            item.add(out)
            output = out
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleEnd(measure: measure) }
        }
    }

    private func handleEnd(measure: Bool) {
        let end = CACurrentMediaTime()
        pendingEnd = measure ? end : nil
        seekDoneAt = nil
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            let t = CACurrentMediaTime()
            Task { @MainActor in
                guard let self else { return }
                self.seekDoneAt = t
                self.player.play()
                if measure { self.log(String(format: "%@ loop: seek completed %.1f ms after end", self.name, (t - end) * 1000)) }
            }
        }
    }

    /// Called per display-link tick; logs the gap from end-of-item to the first new decoded frame.
    func pollLoopFrame(hostTime: CFTimeInterval) {
        guard let end = pendingEnd, seekDoneAt != nil, let output else { return }
        let itemTime = output.itemTime(forHostTime: hostTime)
        if output.hasNewPixelBuffer(forItemTime: itemTime), itemTime.seconds < 0.5 {
            log(String(format: "%@ loop: first new frame %.1f ms after end", name, (hostTime - end) * 1000))
            pendingEnd = nil
        }
    }

    func summary() -> String {
        let ready = readyAt.map { String(format: "%.0fms", ($0 - attachTime) * 1000) } ?? "NOT READY"
        let item = player.currentItem
        return "\(name) player=\(player.status.rawValue) item=\(item?.status.rawValue ?? -1) rate=\(player.rate) "
            + String(format: "t=%.2fs ", player.currentTime().seconds)
            + "ready=\(ready) err=\(item?.error.map { "\($0)" } ?? player.error.map { "\($0)" } ?? "none")"
    }

    func teardown() {
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        playerLayer.player = nil
        playerLayer.removeFromSuperlayer()
        poster.removeFromSuperlayer()
    }
}

/// Median / p99 of the last 120 display-link deltas, in ms.
struct VideoSpikeFrameMeter {
    private var deltas: [Double] = []
    private var last: CFTimeInterval?

    mutating func tick(_ t: CFTimeInterval) {
        if let last { deltas.append((t - last) * 1000); if deltas.count > 120 { deltas.removeFirst() } }
        last = t
    }

    var text: String {
        guard deltas.count >= 10 else { return "frame: warming up" }
        let s = deltas.sorted()
        return String(format: "frame ms: median %.2f p99 %.2f max %.2f (n=%d)", s[s.count / 2], s[Int(Double(s.count) * 0.99)], s.last!, s.count)
    }
}
