// VideoPreparationActor.swift

#if canImport(UIKit)
import AVFoundation
import Foundation

/// Loads `AVURLAsset`s off-main and keeps the prepared ones in a small LRU.
///
/// Stores assets, not `AVPlayerItem`s: the asset is `Sendable`, the item is built on the main
/// actor at attach time. Concurrent `prepare` calls for one URL share a single load; the load is
/// cancelled once every waiter is gone. `prefetchFile` downloads whole files with the injected
/// `URLSession` into a disk cache; `prepare` opens the local copy when there is one, else the
/// remote URL (AVFoundation then streams with its own networking).
public actor VideoPreparationActor {
    nonisolated let _executor: DispatchQueueExecutor
    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        _executor.asUnownedSerialExecutor()
    }

    struct InFlight {
        let id: UUID
        let task: Task<AVURLAsset?, Never>
        var waiters: Int
    }

    let budget: Int
    let dimensionCache: DimensionCache?
    let beforeLoad: (@Sendable (URL) async -> Void)?
    var assets: [URL: AVURLAsset] = [:]
    /// Oldest first; the head is the next eviction victim.
    var lruOrder: [URL] = []
    var inFlight: [URL: InFlight] = [:]
    nonisolated let posters = PosterStore()
    /// Poster generations in flight, so a prefetch and a cell share one AVAssetImageGenerator run.
    var posterInFlight: [ImageCacheKey: Task<CGImage?, Never>] = [:]
    /// Disk cache of whole files; `prepare` opens the local copy when there is one.
    nonisolated let files: VideoFileStore
    var fileInFlight: [URL: Task<Void, Never>] = [:]

    /// - Parameters:
    ///   - budget: max prepared assets kept (min 1). Default 8.
    ///   - dimensionCache: when set, a video's natural size is stored under its URL if absent.
    ///   - session: downloads video files for the disk cache (`prefetchFile`).
    ///   - fileDirectory: where cached files live. Default `Caches/VelocityUI-video`.
    public init(
        budget: Int = 8, dimensionCache: DimensionCache? = nil,
        session: URLSession = .shared, fileDirectory: URL? = nil
    ) {
        self.init(
            budget: budget, dimensionCache: dimensionCache, beforeLoad: nil,
            session: session, fileDirectory: fileDirectory)
    }

    init(
        budget: Int, dimensionCache: DimensionCache?, beforeLoad: (@Sendable (URL) async -> Void)?,
        session: URLSession = .shared, fileDirectory: URL? = nil
    ) {
        _executor = DispatchQueueExecutor(label: "velocityui.video.preparation.actor")
        self.budget = max(1, budget)
        self.dimensionCache = dimensionCache
        self.beforeLoad = beforeLoad
        self.files = VideoFileStore(
            directory: fileDirectory ?? VideoFileStore.defaultDirectory(), session: session,
            maxFileBytes: 16 << 20, maxTotalBytes: 200 << 20)
    }

    /// URLs currently prepared, least recently used first.
    var cachedURLs: [URL] { lruOrder }
    var inFlightCount: Int { inFlight.count }

    /// Returns the prepared asset, loading it if needed. Nil when the file is not playable, the
    /// load fails, or the call was cancelled; failures are never cached.
    public func prepare(url: URL) async -> AVURLAsset? {
        if let hit = assets[url] {
            touch(url)
            return hit
        }
        let entry: InFlight
        if let existing = inFlight[url] {
            entry = existing
        } else {
            let id = UUID()
            let task = Task { await self.load(url: url, id: id) }
            entry = InFlight(id: id, task: task, waiters: 0)
        }
        inFlight[url] = entry
        inFlight[url]?.waiters += 1
        let id = entry.id
        let asset = await withTaskCancellationHandler {
            await entry.task.value
        } onCancel: {
            Task { await self.waiterLeft(url: url, id: id) }
        }
        return Task.isCancelled ? nil : asset
    }

    /// Prepared asset for `url`, or nil. Counts as a use for LRU purposes.
    public func asset(for url: URL) -> AVURLAsset? {
        guard let hit = assets[url] else { return nil }
        touch(url)
        return hit
    }

    /// Abandons an in-flight load (the cell left the warm range). Prepared assets are kept.
    public func cancel(url: URL) {
        guard let entry = inFlight.removeValue(forKey: url) else { return }
        entry.task.cancel()
    }

    /// Drops the prepared asset and any in-flight load for `url`.
    public func evict(url: URL) {
        cancel(url: url)
        assets[url] = nil
        lruOrder.removeAll { $0 == url }
    }

    /// Drops everything: assets, in-flight loads and cached posters. Called on memory warning.
    public func evictAll() {
        for entry in inFlight.values { entry.task.cancel() }
        inFlight.removeAll()
        assets.removeAll()
        lruOrder.removeAll()
        for task in posterInFlight.values { task.cancel() }
        for task in fileInFlight.values { task.cancel() }
        fileInFlight.removeAll()
        posterInFlight.removeAll()
        posters.removeAll()
    }

    // MARK: - Private

    private func load(url: URL, id: UUID) async -> AVURLAsset? {
        await beforeLoad?(url)
        var result: AVURLAsset?
        if !Task.isCancelled {
            let asset = AVURLAsset(url: playableURL(for: url))
            if let playable = try? await asset.load(.isPlayable), playable, !Task.isCancelled {
                await storeNaturalSize(of: asset, url: url)
                result = asset
            }
        }
        // Only the entry that still owns the slot may publish; cancel/evict removed it already.
        guard inFlight[url]?.id == id else { return nil }
        inFlight[url] = nil
        guard let result, !Task.isCancelled else { return nil }
        insert(result, for: url)
        return result
    }

    private func storeNaturalSize(of asset: AVURLAsset, url: URL) async {
        guard let cache = dimensionCache, cache.get(url) == nil,
            let track = try? await asset.loadTracks(withMediaType: .video).first,
            let (size, transform) = try? await track.load(.naturalSize, .preferredTransform)
        else { return }
        let oriented = size.applying(transform)
        let natural = CGSize(width: abs(oriented.width), height: abs(oriented.height))
        if natural.width > 0, natural.height > 0 { cache.store(natural, for: url) }
    }

    private func waiterLeft(url: URL, id: UUID) {
        guard var entry = inFlight[url], entry.id == id else { return }
        entry.waiters -= 1
        if entry.waiters <= 0 {
            inFlight[url] = nil
            entry.task.cancel()
        } else {
            inFlight[url] = entry
        }
    }

    private func insert(_ asset: AVURLAsset, for url: URL) {
        assets[url] = asset
        lruOrder.removeAll { $0 == url }
        lruOrder.append(url)
        while lruOrder.count > budget {
            assets[lruOrder.removeFirst()] = nil
        }
    }

    private func touch(_ url: URL) {
        lruOrder.removeAll { $0 == url }
        lruOrder.append(url)
    }
}
#endif
