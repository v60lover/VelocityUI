// GIFPlaybackDriver.swift

#if canImport(UIKit)
import CoreGraphics
import Foundation
import QuartzCore
import UIKit

/// Animates every mounted GIF of one feed from a single display link. Main-actor side of the
/// GIF pipeline: owns per-player clocks and hands frames to hosts; `GIFActor` decodes and holds
/// the frame rings. Sink callbacks only record state; all actor work is fire-and-forget tasks.
@MainActor
public final class GIFPlaybackDriver {
    /// `nonisolated` so `RenderEnvironment` can assert identity (===) in its designated init.
    nonisolated let gifActor: GIFActor
    let signals: GIFPlaybackSignals
    let now: @MainActor () -> TimeInterval
    let usesDisplayLink: Bool

    var entries: [BlockKey: GIFEntry] = [:]
    var isBackgrounded = false
    var isReduceMotion = false
    /// Timestamp of the previous tick; nil right after the link (re)starts.
    var lastTick: TimeInterval?
    var link: CommitLink?
    /// Releases still running per key; a new prepare for the key waits for them.
    var pendingReleases: [BlockKey: (id: UUID, task: Task<Void, Never>)] = [:]
    /// Every task the driver started that may still be running; awaited by tests.
    var inFlight: [UUID: Task<Void, Never>] = [:]
    private nonisolated let observers: ObserverBag

    public nonisolated convenience init(gifActor: GIFActor, notificationCenter: NotificationCenter = .default) {
        self.init(
            gifActor: gifActor, notificationCenter: notificationCenter, signals: .system,
            usesDisplayLink: true, now: { CACurrentMediaTime() })
    }

    /// - Parameter usesDisplayLink: false in tests, which call `tick()` themselves.
    nonisolated init(
        gifActor: GIFActor,
        notificationCenter: NotificationCenter,
        signals: GIFPlaybackSignals,
        usesDisplayLink: Bool,
        now: @escaping @MainActor () -> TimeInterval
    ) {
        self.gifActor = gifActor
        self.signals = signals
        self.usesDisplayLink = usesDisplayLink
        self.now = now
        observers = ObserverBag(center: notificationCenter)
        observers.add(name: UIAccessibility.reduceMotionStatusDidChangeNotification) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshReduceMotion() }
        }
    }

    // MARK: - Registration (called by the scroll container on mount / unmount)

    /// Gives the driver what the sink callbacks do not carry. `size` is in points.
    func register(key: BlockKey, descriptor: GIFDescriptor, size: CGSize, scale: CGFloat, host: any GIFSurfaceHost) {
        refreshReduceMotion()
        let entry = entry(for: key)
        let spec = GIFEntry.Spec(descriptor: descriptor, size: size, scale: scale)
        if entry.spec != spec {
            resetPlayer(entry, releasing: entry.spec != nil)
            entry.spec = spec
            entry.autoplay = descriptor.autoplay
            entry.loopLimit = descriptor.loopCount
            entry.host = host
            prepare(entry)
        } else {
            entry.autoplay = descriptor.autoplay
            if entry.loopLimit != descriptor.loopCount {
                entry.loopLimit = descriptor.loopCount
                if let info = entry.info {
                    entry.clock = GIFPlaybackClock(delays: info.delays, loopLimit: descriptor.loopCount)
                    entry.pending = nil
                }
            }
            entry.host = host
            entry.shownIndex = nil
            showCurrent(entry)
        }
        updateLink()
    }

    /// Drops what `register` gave the key and releases its actor player. Visibility stays until unmount.
    func unregister(key: BlockKey) {
        guard let entry = entries[key], entry.spec != nil else { return }
        resetPlayer(entry, releasing: true)
        entry.spec = nil
        entry.host = nil
        updateLink()
    }

    /// Whether `host` is the host currently registered for `key`.
    func isRegistered(_ key: BlockKey, host: any GIFSurfaceHost) -> Bool {
        entries[key]?.host === host
    }

    func entry(for key: BlockKey) -> GIFEntry {
        if let existing = entries[key] { return existing }
        let created = GIFEntry(key: key)
        entries[key] = created
        return created
    }

    /// Cancels the entry's tasks, forgets its frames and clock, and optionally drops its actor player.
    func resetPlayer(_ entry: GIFEntry, releasing: Bool) {
        entry.generation += 1
        for task in entry.tasks.values { task.cancel() }
        entry.tasks.removeAll()
        entry.info = nil
        entry.clock = nil
        entry.pending = nil
        entry.frames.removeAll()
        entry.requested.removeAll()
        entry.failed.removeAll()
        entry.prefetchRunning = false
        entry.shownIndex = nil
        if releasing { release(entry.key) }
    }

    // MARK: - Playback state

    /// Whether `entry` should advance on the next tick.
    func isPlaying(_ entry: GIFEntry) -> Bool {
        guard entry.host != nil, let clock = entry.clock, clock.frameCount > 1, !clock.isFinished else { return false }
        return entry.autoplay && entry.bucket > 0 && !isBackgrounded && !isReduceMotion
    }

    func refreshReduceMotion() {
        let on = signals.isReduceMotionEnabled()
        guard on != isReduceMotion else { return }
        isReduceMotion = on
        // Both directions restart from frame 0: on freezes there, off plays from the top.
        for entry in entries.values where entry.clock != nil {
            entry.clock?.reset()
            entry.pending = nil
            showCurrent(entry)
        }
        updateLink()
    }
}

/// Per-key state. Lives from mount/register to unmount.
@MainActor
final class GIFEntry {
    /// What a player is built from; a change replaces the actor player.
    struct Spec: Equatable {
        let url: URL?
        let size: CGSize
        let scale: CGFloat
        let contentMode: Int
        let cornerRadius: CGFloat

        init(descriptor: GIFDescriptor, size: CGSize, scale: CGFloat) {
            url = descriptor.url
            self.size = size
            self.scale = scale
            contentMode = descriptor.contentMode
            cornerRadius = descriptor.cornerRadius
        }
    }

    let key: BlockKey
    var spec: Spec?
    var autoplay = true
    var loopLimit = 0
    weak var host: (any GIFSurfaceHost)?
    var isMounted = false
    var bucket = 0
    var info: GIFInfo?
    var clock: GIFPlaybackClock?
    /// A step the clock is waiting to take until its frame arrives.
    var pending: GIFPlaybackClock?
    /// Frames on the main side: the shown one plus a few ahead. The actor ring is the real store.
    var frames: [Int: CGImage] = [:]
    var requested: Set<Int> = []
    var failed: Set<Int> = []
    var shownIndex: Int?
    /// Bumped on every reset; results from an older generation are dropped.
    var generation = 0
    var tasks: [UUID: Task<Void, Never>] = [:]
    var prefetchRunning = false

    init(key: BlockKey) { self.key = key }

    /// The index whose frame the clock wants on screen.
    var targetIndex: Int? { (pending ?? clock)?.index }
}

extension GIFPlaybackDriver: MediaVisibilitySink {
    public func mediaDidMount(_ key: BlockKey, kind: MediaKind) {
        guard kind == .gif else { return }
        entry(for: key).isMounted = true
    }

    public func mediaDidUnmount(_ key: BlockKey) {
        guard let entry = entries.removeValue(forKey: key) else { return }
        resetPlayer(entry, releasing: entry.spec != nil)
        updateLink()
    }

    public func mediaVisibilityDidChange(_ key: BlockKey, bucket: Int) {
        guard let entry = entries[key] else { return }
        let wasPlaying = isPlaying(entry)
        entry.bucket = bucket
        if entry.info != nil { setActorVisibility(entry) }
        if wasPlaying != isPlaying(entry) { updateLink() }
    }

    public func mediaAppDidEnterBackground() {
        isBackgrounded = true
        updateLink()
    }

    public func mediaAppWillEnterForeground() {
        isBackgrounded = false
        refreshReduceMotion()
        updateLink()
    }

    /// Drops every main-side frame except the one on screen; `GIFActor` is evicted separately.
    public func mediaDidReceiveMemoryWarning() {
        for entry in entries.values {
            entry.frames = entry.shownIndex.flatMap { i in entry.frames[i].map { [i: $0] } } ?? [:]
        }
    }
}
#endif
