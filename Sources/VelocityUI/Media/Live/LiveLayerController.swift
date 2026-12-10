// LiveLayerController.swift

#if canImport(UIKit)
import QuartzCore

/// Decides which `LiveLayerNode`s get a live layer. Sibling of `GIFPlaybackDriver` and
/// `VideoController` on the shared visibility channel; it shares no code with video.
///
/// Sink and registration calls only record state. `commit()` runs once per frame from a display
/// link that ticks only while work is pending, and builds at most one layer and removes at most
/// one per commit: a 50-layer tree takes ~0.6 ms to mount, removal of a big tree can spike to ~4 ms.
@MainActor
public final class LiveLayerController {
    /// Live layers that may exist at once; past it, items rest on their poster.
    public nonisolated let maxLive: Int

    nonisolated let store: LiveLayerStore
    /// Resting-frame bitmaps shared by every cell of the feed.
    nonisolated let posters = LivePosterCache()
    let now: @MainActor () -> TimeInterval
    var entries: [BlockKey: LiveEntry] = [:]
    /// Detached layers waiting to leave the tree, oldest first.
    var teardownQueue: [CALayer] = []
    var isBackgrounded = false
    var mountCount = 0
    nonisolated let usesDisplayLink: Bool
    /// Created on the first commit request; the init stays nonisolated for `RenderEnvironment`.
    var commitLink: CommitLink?

    nonisolated static let maxLiveLimit = 16

    /// - Parameter maxLive: clamped to `1...16`.
    public nonisolated convenience init(maxLive: Int = 6) {
        self.init(maxLive: maxLive, store: LiveLayerStore(), now: { CACurrentMediaTime() }, usesDisplayLink: true)
    }

    /// - Parameter usesDisplayLink: false in tests, which call `commit()` themselves.
    nonisolated init(
        maxLive: Int, store: LiveLayerStore, now: @escaping @MainActor () -> TimeInterval, usesDisplayLink: Bool
    ) {
        self.maxLive = min(max(1, maxLive), Self.maxLiveLimit)
        self.store = store
        self.now = now
        self.usesDisplayLink = usesDisplayLink
    }

    // MARK: - Registration (called by the cell on layout and recycle)

    /// Gives the controller the node and the slot it plays in. Safe to call on every layout:
    /// a `.once` trigger is checked against the store, which plays each new value only once.
    func register(key: BlockKey, descriptor: LiveLayerDescriptor, host: any LiveSurfaceHost) {
        let entry = entry(for: key)
        if entry.host !== host || entry.descriptor.map({ !Self.sameContent($0, descriptor) }) ?? false {
            release(entry)
        }
        entry.descriptor = descriptor
        entry.host = host
        if descriptor.playback == .once, store.shouldPlayOnce(key, trigger: descriptor.trigger) {
            release(entry)
            entry.wantsPlay = true
        }
        setNeedsCommit()
    }

    /// Whether `host` is the slot currently registered for `key`.
    func isRegistered(_ key: BlockKey, host: any LiveSurfaceHost) -> Bool {
        entries[key]?.host === host
    }

    /// The cell let go of the slot (recycle or the node left the cell). The poster shows right away.
    func unregister(key: BlockKey) {
        guard let entry = entries[key] else { return }
        release(entry)
        entry.wantsPlay = false
        entry.descriptor = nil
        entry.host = nil
        setNeedsCommit()
    }

    func entry(for key: BlockKey) -> LiveEntry {
        if let existing = entries[key] { return existing }
        let created = LiveEntry(key: key)
        entries[key] = created
        return created
    }

    /// Hides the entry's layer now and queues its removal for a later commit.
    func release(_ entry: LiveEntry) {
        guard let layer = entry.layer else { return }
        entry.host?.detachLiveLayer(layer)
        entry.layer = nil
        entry.playUntil = nil
        teardownQueue.append(layer)
        setNeedsCommit()
    }

    func setNeedsCommit() {
        if usesDisplayLink, commitLink == nil { commitLink = CommitLink { [weak self] in self?.commit() } }
        commitLink?.setRunning(true)
    }

    private static func sameContent(_ a: LiveLayerDescriptor, _ b: LiveLayerDescriptor) -> Bool {
        a.size == b.size && a.playback == b.playback && AnyHashable(a.content) == AnyHashable(b.content)
    }
}

/// Per-key state. Lives from mount (or register) to unmount.
@MainActor
final class LiveEntry {
    let key: BlockKey
    var descriptor: LiveLayerDescriptor?
    weak var host: (any LiveSurfaceHost)?
    var bucket = 0
    var isMounted = false
    /// A `.once` trigger changed and its play has not started yet.
    var wantsPlay = false
    var layer: CALayer?
    /// When a playing `.once` ends; nil for `.loop` and when idle.
    var playUntil: TimeInterval?

    init(key: BlockKey) { self.key = key }
    var isLoop: Bool { descriptor?.playback == .loop }
}

extension LiveLayerController: MediaVisibilitySink {
    public func mediaDidMount(_ key: BlockKey, kind: MediaKind) {
        guard kind == .live else { return }
        entry(for: key).isMounted = true
        setNeedsCommit()
    }

    public func mediaDidUnmount(_ key: BlockKey) {
        guard let entry = entries.removeValue(forKey: key) else { return }
        release(entry)
    }

    public func mediaVisibilityDidChange(_ key: BlockKey, bucket: Int) {
        guard let entry = entries[key], entry.bucket != bucket else { return }
        entry.bucket = bucket
        setNeedsCommit()
    }

    public func mediaAppDidEnterBackground() {
        isBackgrounded = true
        for entry in entries.values { release(entry) }
    }

    public func mediaAppWillEnterForeground() {
        isBackgrounded = false
        setNeedsCommit()
    }

    /// Posters stay; every live layer goes.
    public func mediaDidReceiveMemoryWarning() {
        for entry in entries.values { release(entry) }
    }
}
#endif
