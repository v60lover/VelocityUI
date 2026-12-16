// VideoController.swift

#if canImport(UIKit)
import AVFoundation
import Foundation
import QuartzCore
import UIKit

/// Owns the small pool of `AVPlayer`s and decides which video attaches, plays, pauses or is evicted.
///
/// Sink callbacks only record state and ask for a commit; attach/play/pause decisions run in
/// `commit()`, at most once per frame and with at most one attach per commit. Nothing here
/// awaits on the scroll path: asset preparation is a fire-and-forget `Task` whose result is
/// picked up by the next commit.
@MainActor
final class VideoController {
    /// Players that may be attached at once; also the number that may play at once.
    public let maxAttached: Int
    public var maxPlaying: Int { maxAttached }
    public let audioPolicy: VideoAudioPolicy
    /// `nonisolated` so RenderEnvironment can assert identity (===) in its designated init.
    nonisolated let videoPreparation: VideoPreparationActor

    let configuration: VideoPlaybackConfiguration
    let signals: VideoPlaybackSignals
    let now: @MainActor () -> TimeInterval
    let audioConfigurator: any VideoAudioSessionConfiguring
    /// Serial queue that runs the audio-session call; keeps it off the main thread.
    let audioQueue: DispatchQueue
    let notificationCenter: NotificationCenter

    var entries: [BlockKey: VideoEntry] = [:]
    var slots: [PlayerSlot] = []
    var attachCounter = 0
    var isBackgrounded = false
    var audioApplied = false
    var needsCommit = false
    /// Shelves being dragged right now; new playback waits for zero.
    var interactionCount = 0
    /// Completed loop seeks; a diagnostic counter.
    var loopRestartCount = 0
    var commitLink: CommitLink?
    /// Keys that count as invisible while a zoom detail covers their feed.
    var coveredKeys: Set<BlockKey> = []
    /// A zoom handoff waiting for its target video to register.
    var pendingHandOff: PendingVideoHandOff?
    private var observers: ObserverBag?

    /// Hard ceiling on `maxAttached`; the decoder test played 8 at once on an iPhone 17.
    static let maxAttachedLimit = 8

    /// - Parameter maxAttached: clamped to `1...8`.
    public convenience init(
        videoPreparation: VideoPreparationActor,
        maxAttached: Int = 3,
        audioPolicy: VideoAudioPolicy = .ambientMixWithOthers,
        notificationCenter: NotificationCenter = .default
    ) {
        self.init(
            videoPreparation: videoPreparation, maxAttached: maxAttached, audioPolicy: audioPolicy,
            notificationCenter: notificationCenter, configuration: .init(), signals: .system,
            scheduling: .displayLink, now: { CACurrentMediaTime() },
            audioConfigurator: SystemAudioSessionConfigurator())
    }

    init(
        videoPreparation: VideoPreparationActor,
        maxAttached: Int,
        audioPolicy: VideoAudioPolicy,
        notificationCenter: NotificationCenter,
        configuration: VideoPlaybackConfiguration,
        signals: VideoPlaybackSignals,
        scheduling: VideoCommitScheduling,
        now: @escaping @MainActor () -> TimeInterval,
        audioConfigurator: any VideoAudioSessionConfiguring,
        audioQueue: DispatchQueue = DispatchQueue(label: "VelocityUI.VideoController.audio", qos: .utility)
    ) {
        self.videoPreparation = videoPreparation
        self.maxAttached = min(max(1, maxAttached), Self.maxAttachedLimit)
        self.audioPolicy = audioPolicy
        self.notificationCenter = notificationCenter
        self.configuration = configuration
        self.signals = signals
        self.now = now
        self.audioConfigurator = audioConfigurator
        self.audioQueue = audioQueue
        if scheduling == .displayLink { commitLink = CommitLink { [weak self] in self?.commit() } }
        observers = makeObservers()
    }

    // MARK: - Registration (called by the scroll container on mount / unmount)

    /// Gives the controller what the sink callbacks do not carry. Call on mount of a video
    /// fragment, with the same `key` later passed to the sink. `pixelSize` is the cell size in pixels.
    func register(key: BlockKey, descriptor: VideoDescriptor, pixelSize: CGSize, host: any VideoSurfaceHost) {
        applyAudioPolicyOnce()
        let entry = entry(for: key)
        if entry.descriptor?.url != descriptor.url {
            resetPlayback(of: entry)
            entry.resumeTime = nil
        }
        entry.descriptor = descriptor
        entry.pixelSize = pixelSize
        entry.host = host
        entry.slot?.player.isMuted = descriptor.muted
        if pendingHandOff != nil { completeHandOff(to: entry) }
        setNeedsCommit()
    }

    /// Fire-and-forget, once per controller; `setCategory` can block, so never on main.
    private func applyAudioPolicyOnce() {
        guard !audioApplied else { return }
        audioApplied = true
        let configurator = audioConfigurator
        let policy = audioPolicy
        audioQueue.async { configurator.apply(policy) }
    }

    /// Drops what `register` gave the key: detaches its player (the host shows its poster) and
    /// frees the slot. The visibility state stays until the sink unmounts the key.
    func unregister(key: BlockKey) {
        guard let entry = entries[key] else { return }
        resetPlayback(of: entry)
        entry.descriptor = nil
        entry.host = nil
        setNeedsCommit()
    }

    /// Whether `host` is the host currently registered for `key`.
    func isRegistered(_ key: BlockKey, host: any VideoSurfaceHost) -> Bool {
        entries[key]?.host === host
    }

    /// Removes the key entirely, including its visibility state.
    private func forget(_ key: BlockKey) {
        guard entries[key] != nil else { return }
        unregister(key: key)
        entries[key] = nil
    }

    func entry(for key: BlockKey) -> VideoEntry {
        if let existing = entries[key] { return existing }
        let created = VideoEntry(key: key)
        entries[key] = created
        return created
    }

    func setNeedsCommit() {
        needsCommit = true
        commitLink?.setRunning(true)
    }

    private func makeObservers() -> ObserverBag {
        let bag = ObserverBag(center: notificationCenter)
        bag.add(name: .AVPlayerItemDidPlayToEndTime) { [weak self] note in
            let id = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated { if let id { self?.itemDidPlayToEnd(id) } }
        }
        for name in [UIAccessibility.videoAutoplayStatusDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
            bag.add(name: name) { [weak self] _ in MainActor.assumeIsolated { self?.setNeedsCommit() } }
        }
        return bag
    }
}

/// Per-key state. Lives from register/mount to unregister/unmount.
@MainActor
final class VideoEntry {
    let key: BlockKey
    var descriptor: VideoDescriptor?
    var pixelSize: CGSize = .zero
    weak var host: (any VideoSurfaceHost)?
    var bucket = 0
    /// When the bucket first reached the attach threshold; nil while below it.
    var aboveSince: TimeInterval?
    var asset: AVURLAsset?
    var fetch: Task<Void, Never>?
    var failed = false
    var slot: PlayerSlot?
    var attachSeq = 0
    /// Gap in points to the visible area, reported by the scroll container; nil if never reported.
    var distance: CGFloat?
    /// Where playback stopped when the slot was taken; the next attach continues from here.
    var resumeTime: CMTime?
    /// When the current slot was attached; nil while detached.
    var attachedAt: TimeInterval?

    init(key: BlockKey) { self.key = key }
    var visibility: Double { Double(bucket) / 10 }
    var isPlaying: Bool { slot?.isPlaying ?? false }
}

/// Removes its notification observers when the controller goes away.
final class ObserverBag: @unchecked Sendable {
    // Written only during init-time setup on the main actor, read in deinit.
    private let center: NotificationCenter
    private var tokens: [NSObjectProtocol] = []

    init(center: NotificationCenter) { self.center = center }

    func add(name: Notification.Name, using block: @escaping @Sendable (Notification) -> Void) {
        tokens.append(center.addObserver(forName: name, object: nil, queue: .main, using: block))
    }

    deinit { for token in tokens { center.removeObserver(token) } }
}

extension VideoController: MediaVisibilitySink {
    public func mediaDidMount(_ key: BlockKey, kind: MediaKind) {
        guard kind == .video else { return }
        _ = entry(for: key)
    }

    public func mediaDidUnmount(_ key: BlockKey) { forget(key) }

    public func mediaVisibilityDidChange(_ key: BlockKey, bucket: Int) {
        guard let entry = entries[key] else { return }
        entry.bucket = bucket
        let above = entry.visibility >= configuration.attachThreshold - 1e-9
        if above, entry.aboveSince == nil { entry.aboveSince = now() }
        if !above { entry.aboveSince = nil }
        setNeedsCommit()
    }

    public func mediaAppDidEnterBackground() {
        isBackgrounded = true
        for slot in slots where slot.isPlaying { pause(slot) }
        setNeedsCommit()
    }

    public func mediaAppWillEnterForeground() {
        isBackgrounded = false
        setNeedsCommit()
    }

    public func mediaDidReceiveMemoryWarning() { releaseIdlePlayers() }
}
#endif
