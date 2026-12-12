// GIFActor.swift

#if canImport(UIKit)
import CoreGraphics
import Foundation
import ImageIO

/// Layer 4 GIF pipeline: coalesced byte fetch per URL, one `CGImageSource` and one bounded frame
/// ring per player, decode under a per-feed cap. Frames are BGRA8888 premultiplied, downsampled and
/// rounded at decode. Holds frames only — never a layer; the main-actor driver sets `contents`.
public actor GIFActor {
    nonisolated let _executor: DispatchQueueExecutor
    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        _executor.asUnownedSerialExecutor()
    }

    public nonisolated let budget: GIFMemoryBudget
    private let session: URLSession
    let now: @Sendable () -> TimeInterval
    /// `internal`: read by `GIFActor+TestHooks.swift`.
    let decodeSemaphore: AsyncSemaphore
    private let visibleQueue = DispatchQueue(
        label: "velocityui.gif.decode.visible", qos: .userInitiated, attributes: .concurrent)
    let prefetchQueue = DispatchQueue(
        label: "velocityui.gif.decode.prefetch", qos: .utility, attributes: .concurrent)

    var players: [BlockKey: GIFPlayer] = [:]
    /// Compressed bytes per URL, kept while any player uses them; players share them (doc F8).
    var bytes: [URL: Data] = [:]
    /// First frames decoded ahead of mount by `prefetchFirstFrame`, keyed like images.
    nonisolated let firstFrames = PosterStore()
    private var fetches: [URL: Task<Data?, Never>] = [:]
    var pressure = GIFPressureState()
    /// Running totals read by `stats()`.
    var counters = GIFActorCounters()
    let _testHooks = GIFActorTestHooks()

    /// - Parameters:
    ///   - session: Same session as `ImageActor`; `.shared` only as the default.
    ///   - budget: RAM-tier budget, computed once by `RenderEnvironment`.
    ///   - maxConcurrentDecodes: Per-feed decode cap.
    ///   - now: Monotonic seconds for the memory-warning cool-down; tests inject a fake clock.
    public init(
        session: URLSession = .shared,
        budget: GIFMemoryBudget = .standard,
        maxConcurrentDecodes: Int = 2,
        now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        _executor = DispatchQueueExecutor(label: "velocityui.gif.actor")
        self.session = session
        self.budget = budget
        self.now = now
        decodeSemaphore = AsyncSemaphore(value: maxConcurrentDecodes)
    }

    // MARK: - Players

    /// Fetches (coalesced per URL) and opens a player for `key`. Returns the existing player's info
    /// when `key` already plays the same spec; a different spec replaces it. Nil on fetch/parse failure
    /// or caller cancellation — cancel the calling task on unmount, `release` cannot stop a pending fetch.
    public func prepare(
        _ key: BlockKey,
        url: URL,
        targetSize: CGSize,
        contentMode: VContentMode = .fill,
        cornerRadius: CGFloat,
        scale: CGFloat
    ) async -> GIFInfo? {
        let spec = GIFFrameSpec(
            url: url, targetSize: targetSize, contentMode: contentMode, cornerRadius: cornerRadius, scale: scale)
        guard spec.pixelWidth > 0, spec.pixelHeight > 0 else { return nil }
        if let existing = players[key] {
            if existing.spec == spec { return existing.info }
            drop(key, keepingBytesFor: url)
        }
        guard let data = await fetchBytes(url) else { return nil }
        // Reentrancy: another prepare for this key may have finished during the fetch.
        if let existing = players[key] {
            if existing.spec == spec { return existing.info }
            drop(key, keepingBytesFor: url)
        }
        guard !Task.isCancelled, let source = GIFFrameSource(data: data, spec: spec) else {
            dropBytesIfUnused(url)
            return nil
        }
        let info = source.info(budget: budget, frameBytes: spec.frameBytes)
        players[key] = GIFPlayer(spec: spec, source: source, info: info)
        bytes[url] = data
        return info
    }

    /// Drops a player entirely: cancels its decodes, frees its ring, and frees the bytes when no
    /// other player uses the URL.
    public func release(_ key: BlockKey) {
        drop(key, keepingBytesFor: nil)
    }

    /// Visibility bucket `0...10` from the driver. 0 (paused) keeps only the current frame; the bucket
    /// also orders who shrinks first under the feed ceiling.
    public func setVisibility(_ bucket: Int, for key: BlockKey) {
        guard let player = players[key] else { return }
        player.bucket = min(max(bucket, 0), 10)
        if player.bucket == 0 { trim(player, to: 1) }
    }

    // MARK: - Frames

    /// Frame `index` (wrapped) for `key` at visible priority; marks it the player's current frame.
    /// A resident frame returns without decoding. Nil for an unknown key or a failed decode.
    public func frame(at index: Int, for key: BlockKey) async -> CGImage? {
        guard let player = players[key] else { return nil }
        let i = wrap(index, player)
        player.current = i
        if let resident = player.frames[i] { return resident }
        return await decode(i, player: player, key: key, priority: .visible)
    }

    /// Decodes up to `count` frames after `index` at prefetch priority, in order, stopping at the end
    /// of the ring's window ahead of the current frame or at the feed ceiling. Cancelling the caller
    /// stops before the next frame.
    public func prefetch(after index: Int, count: Int, for key: BlockKey) async {
        guard let player = players[key], player.info.frameCount > 1, count > 0 else { return }
        for step in 1...min(count, player.info.frameCount - 1) {
            guard players[key] === player, !Task.isCancelled else { return }
            let i = wrap(index + step, player)
            if player.frames[i] != nil || player.decodes[i] != nil { continue }
            guard hasRoom(for: player, index: i) else { return }
            _ = await decode(i, player: player, key: key, priority: .ahead)
        }
    }

    /// Memory warning: every ring drops to its current frame, ImageIO's caches are cleared, and rings
    /// stay at 1 frame for a cool-down; after the third warning they stay at 1 frame for good.
    public func evictAll() {
        pressure.warnings += 1
        counters.memoryWarnings += 1
        pressure.refillAt = now() + GIFPressureState.coolDown
        for player in players.values {
            trim(player, to: 1)
            player.source.removeCaches()
        }
        firstFrames.removeAll()
    }

    /// No-op: the display link lives in the main-actor playback driver, not here.
    public func stopDisplayLinks(cohort: ObjectIdentifier) {}

    // MARK: - Private

    private func wrap(_ index: Int, _ player: GIFPlayer) -> Int {
        let n = player.info.frameCount
        return ((index % n) + n) % n
    }

    /// A re-prepare of the same URL at another size keeps the bytes, so it does not refetch.
    private func drop(_ key: BlockKey, keepingBytesFor kept: URL?) {
        guard let player = players.removeValue(forKey: key) else { return }
        for decode in player.decodes.values { decode.task.cancel() }
        player.decodes.removeAll()
        player.frames.removeAll()
        if player.spec.url != kept { dropBytesIfUnused(player.spec.url) }
    }

    private func dropBytesIfUnused(_ url: URL) {
        guard !players.values.contains(where: { $0.spec.url == url }) else { return }
        bytes[url] = nil
    }

    func fetchBytes(_ url: URL) async -> Data? {
        if let data = bytes[url] { return data }
        if let running = fetches[url] { return await running.value }
        guard !Task.isCancelled else { return nil }
        let session = self.session
        let task = Task<Data?, Never> { await Self.load(url, session: session) }
        fetches[url] = task
        counters.fetches += 1
        let data = await task.value
        fetches[url] = nil
        return data
    }

    private nonisolated static func load(_ url: URL, session: URLSession) async -> Data? {
        // file:// is read in-process: nsurlsessiond cannot reach the app sandbox on device.
        if url.isFileURL { return try? Data(contentsOf: url) }
        guard let (data, response) = try? await session.data(from: url) else { return nil }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) { return nil }
        return data
    }

    /// Joins or starts the decode of frame `index`; the starter stores the result in the ring.
    /// A visible joiner lifts a queued prefetch decode to visible priority.
    private func decode(_ index: Int, player: GIFPlayer, key: BlockKey, priority: DecodePriority) async -> CGImage? {
        if let running = player.decodes[index] {
            if priority < running.priority {
                player.decodes[index]?.priority = priority
                await decodeSemaphore.elevate(id: running.id, to: priority)
            }
            return await running.task.value
        }
        let id = UUID()
        let source = player.source
        let spec = player.spec
        let task = Task<CGImage?, Never> {
            await self.runDecode(index, source: source, spec: spec, key: key, id: id, priority: priority)
        }
        player.decodes[index] = GIFPlayer.InFlightDecode(task: task, id: id, priority: priority)
        counters.decodes += 1
        let image = await task.value
        // Released or replaced while decoding: the frame belongs to nobody.
        guard players[key] === player else { return nil }
        player.decodes[index] = nil
        if let image { insert(image, at: index, into: player) }
        return image
    }

    /// Takes a decode slot, decodes on the queue matching the (possibly elevated) priority, and gives
    /// the slot back on every path: `wait()` throwing consumes none, later exits signal.
    private func runDecode(
        _ index: Int, source: GIFFrameSource, spec: GIFFrameSpec, key: BlockKey, id: UUID, priority: DecodePriority
    ) async -> CGImage? {
        do {
            try await decodeSemaphore.wait(id: id, priority: priority)
        } catch {
            return nil
        }
        if let gate = _testHooks.decodeBodyGate { await gate() }
        guard !Task.isCancelled else {
            await decodeSemaphore.signal()
            return nil
        }
        let effective = players[key]?.decodes[index]?.priority ?? priority
        let queue = effective == .visible ? visibleQueue : prefetchQueue
        let semaphore = decodeSemaphore
        return await withCheckedContinuation { continuation in
            queue.async {
                let image = source.decodeFrame(index, spec: spec)
                // Free the slot before resuming so the next waiter need not wait for the actor hop.
                Task { await semaphore.signal() }
                continuation.resume(returning: image)
            }
        }
    }
}
#endif
