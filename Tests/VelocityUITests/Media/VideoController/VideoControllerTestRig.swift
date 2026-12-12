// VideoControllerTestRig.swift

import AVFoundation
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class RecordingHost: VideoSurfaceHost {
    let container = CALayer()
    var installCount = 0
    var removeCount = 0
    var readyCount = 0
    var onReady: (() -> Void)?
    func installPlayerLayer(_ layer: AVPlayerLayer) { installCount += 1; layer.frame = CGRect(x: 0, y: 0, width: 320, height: 180); container.addSublayer(layer) }
    func removePlayerLayer(_ layer: AVPlayerLayer) { removeCount += 1; layer.removeFromSuperlayer() }
    func playerLayerDidBecomeReady(_ layer: AVPlayerLayer) { readyCount += 1; onReady?() }
    var frozenFrames: [CGImage] = []
    func showFrozenFrame(_ image: CGImage) { frozenFrames.append(image) }
}

final class RecordingAudioConfigurator: VideoAudioSessionConfiguring, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [(policy: VideoAudioPolicy, onMain: Bool)] = []
    func apply(_ policy: VideoAudioPolicy) {
        lock.lock(); defer { lock.unlock() }
        calls.append((policy, Thread.isMainThread))
    }
    var applied: [VideoAudioPolicy] { lock.lock(); defer { lock.unlock() }; return calls.map(\.policy) }
    var appliedOnMain: [Bool] { lock.lock(); defer { lock.unlock() }; return calls.map(\.onMain) }
}

/// Controller wired with a manual commit, an injected clock and fake autoplay signals.
@MainActor
final class VideoRig {
    let audio = RecordingAudioConfigurator()
    let center = NotificationCenter()
    let preparation = VideoPreparationActor()
    let controller: VideoController
    let audioQueue = DispatchQueue(label: "VideoRig.audio")
    var hosts: [BlockKey: RecordingHost] = [:]
    var urls: [BlockKey: URL] = [:]

    init(maxAttached: Int = 3, policy: VideoAudioPolicy = .ambientMixWithOthers) {
        let recorder = audio
        let state = StateBox()
        self.state = state
        controller = VideoController(
            videoPreparation: preparation, maxAttached: maxAttached, audioPolicy: policy,
            notificationCenter: center, configuration: .init(),
            signals: VideoPlaybackSignals { state.autoplayAllowed },
            scheduling: .manual, now: { state.time }, audioConfigurator: recorder, audioQueue: audioQueue)
    }

    @MainActor final class StateBox {
        var time: TimeInterval = 1000
        var autoplayAllowed = true
    }
    let state: StateBox

    /// Waits for the audio queue to run everything queued so far.
    func drainAudio() { audioQueue.sync {} }

    func advance(_ dt: TimeInterval) { state.time += dt }
    func setAutoplay(_ allowed: Bool) { state.autoplayAllowed = allowed }

    static func key(_ i: Int) -> BlockKey { BlockKey(itemID: "video", index: i) }

    func descriptor(url: URL, threshold: CGFloat? = 0.6, loop: Bool = false, muted: Bool = true,
                    cornerRadius: CGFloat = 0) -> VideoDescriptor {
        VideoDescriptor(url: url, autoplayThreshold: threshold, muted: muted, loopEnabled: loop,
                        layoutHash: 0, appearanceHash: 0, cornerRadius: cornerRadius)
    }

    /// Registers and mounts `key`, then reports `bucket`.
    @discardableResult
    func mount(_ i: Int, url: URL, bucket: Int, threshold: CGFloat? = 0.6, loop: Bool = false,
               muted: Bool = true, cornerRadius: CGFloat = 0) -> BlockKey {
        let key = Self.key(i)
        let host = RecordingHost()
        hosts[key] = host
        controller.register(
            key: key, descriptor: descriptor(url: url, threshold: threshold, loop: loop, muted: muted,
                                             cornerRadius: cornerRadius),
            pixelSize: CGSize(width: 320, height: 180), host: host)
        controller.mediaDidMount(key, kind: .video)
        controller.mediaVisibilityDidChange(key, bucket: bucket)
        return key
    }

    func setBucket(_ i: Int, _ bucket: Int) { controller.mediaVisibilityDidChange(Self.key(i), bucket: bucket) }

    /// Starts fetches, waits for them, lets the dwell pass, then commits once.
    func settleAndCommit() async {
        controller.commit()
        await controller._settleFetches()
        advance(0.2)
        controller.commit()
    }
}

extension XCTestCase {
    /// Yields to the main queue until `condition` holds; for real AVFoundation callbacks.
    @MainActor
    func spin(timeout: TimeInterval = 10, until condition: @escaping @MainActor () -> Bool) async -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition(), Date() < deadline { await Task.yield() }
        return condition()
    }
}
