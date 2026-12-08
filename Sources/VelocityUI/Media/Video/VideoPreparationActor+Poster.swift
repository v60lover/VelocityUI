// VideoPreparationActor+Poster.swift

#if canImport(UIKit)
import AVFoundation
import CoreGraphics
import Foundation

/// Decoded posters keyed like `ImageActor`'s cache, byte-bounded. `@unchecked Sendable`:
/// `NSCache` is thread-safe and the entries are immutable.
final class PosterStore: @unchecked Sendable {
    private final class Entry {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }
    private let cache = NSCache<ImageCacheKey, Entry>()

    init(byteLimit: Int = 16 * 1024 * 1024) { cache.totalCostLimit = byteLimit }

    func image(for key: ImageCacheKey) -> CGImage? { cache.object(forKey: key)?.image }

    func store(_ image: CGImage, for key: ImageCacheKey) {
        cache.setObject(Entry(image), forKey: key, cost: image.bytesPerRow * image.height)
    }

    func removeAll() { cache.removeAllObjects() }
}

extension VideoPreparationActor {
    /// Synchronous cache lookup of a generated poster; nil on a miss.
    public nonisolated func cachedPoster(
        for url: URL, targetSize: CGSize, scale: CGFloat,
        contentMode: VContentMode = .fill, cornerRadius: CGFloat = 0
    ) -> CGImage? {
        posters.image(for: ImageCacheKey(
            url: url, targetSize: targetSize, contentMode: contentMode,
            cornerRadius: cornerRadius, scale: scale))
    }

    /// First-frame poster for a video with no `posterURL`, as BGRA8888 premultiplied at exactly
    /// `targetSize * scale` pixels, rounded at decode. Cached per (url, size, mode, radius, scale).
    /// Concurrent same-key calls share one generation; a cancelled caller stops waiting, the
    /// generation still lands in the cache. Nil when the asset or the frame is unavailable.
    public func poster(
        for url: URL,
        targetSize: CGSize,
        scale: CGFloat,
        contentMode: VContentMode = .fill,
        cornerRadius: CGFloat = 0
    ) async -> CGImage? {
        let key = ImageCacheKey(
            url: url, targetSize: targetSize, contentMode: contentMode,
            cornerRadius: cornerRadius, scale: scale)
        if let hit = posters.image(for: key) { return hit }
        let task: Task<CGImage?, Never>
        if let existing = posterInFlight[key] {
            task = existing
        } else {
            task = Task {
                await self.generatePoster(
                    url: url, key: key, targetSize: targetSize, scale: scale,
                    contentMode: contentMode, cornerRadius: cornerRadius)
            }
            posterInFlight[key] = task
        }
        let image = await task.value
        if posterInFlight[key] == task { posterInFlight[key] = nil }
        guard !Task.isCancelled else { return nil }
        return image
    }

    /// Warms the poster cache ahead of mount; same work and cache as `poster(for:)`.
    public func prefetchPoster(
        for url: URL, targetSize: CGSize, scale: CGFloat,
        contentMode: VContentMode = .fill, cornerRadius: CGFloat = 0
    ) async {
        _ = await poster(
            for: url, targetSize: targetSize, scale: scale,
            contentMode: contentMode, cornerRadius: cornerRadius)
    }

    /// The frame at `time`, sized and rounded like a poster; not cached. Used to hold an evicted
    /// player's last frame on screen.
    public func frame(
        for url: URL, at time: CMTime, targetSize: CGSize, scale: CGFloat,
        contentMode: VContentMode = .fill, cornerRadius: CGFloat = 0
    ) async -> CGImage? {
        await decodeFrame(
            url: url, at: time, exact: true, targetSize: targetSize, scale: scale,
            contentMode: contentMode, cornerRadius: cornerRadius)
    }

    private func generatePoster(
        url: URL, key: ImageCacheKey, targetSize: CGSize, scale: CGFloat,
        contentMode: VContentMode, cornerRadius: CGFloat
    ) async -> CGImage? {
        guard let poster = await decodeFrame(
            url: url, at: .zero, exact: false, targetSize: targetSize, scale: scale,
            contentMode: contentMode, cornerRadius: cornerRadius) else { return nil }
        // evictAll cancels this task; a memory warning must not be refilled by a late frame.
        guard !Task.isCancelled else { return nil }
        posters.store(poster, for: key)
        return poster
    }

    private func decodeFrame(
        url: URL, at time: CMTime, exact: Bool, targetSize: CGSize, scale: CGFloat,
        contentMode: VContentMode, cornerRadius: CGFloat
    ) async -> CGImage? {
        guard let asset = await prepare(url: url) else { return nil }
        let w = pixelLength(targetSize.width, scale: scale)
        let h = pixelLength(targetSize.height, scale: scale)
        guard w > 0, h > 0 else { return nil }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        if exact {
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
        }
        // maximumSize fits the frame inside the box; .fill needs both sides covered, so it decodes
        // at full size and lets normaliseAndRound crop and downsample.
        if contentMode != .fill { generator.maximumSize = CGSize(width: w, height: h) }
        guard let (frame, _) = try? await generator.image(at: time) else { return nil }
        return normaliseAndRound(
            frame, targetSize: targetSize, cornerRadius: cornerRadius,
            scale: scale, contentMode: contentMode)
    }
}
#endif
