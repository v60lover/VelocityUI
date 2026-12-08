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
    /// Nil when the asset cannot be prepared or the frame cannot be generated.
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
        guard let asset = await prepare(url: url), !Task.isCancelled else { return nil }
        let w = pixelLength(targetSize.width, scale: scale)
        let h = pixelLength(targetSize.height, scale: scale)
        guard w > 0, h > 0 else { return nil }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        // maximumSize fits the frame inside the box; .fill needs both sides covered, so it decodes
        // at full size and lets normaliseAndRound crop and downsample.
        if contentMode != .fill { generator.maximumSize = CGSize(width: w, height: h) }
        guard let (frame, _) = try? await generator.image(at: .zero), !Task.isCancelled,
            let poster = normaliseAndRound(
                frame, targetSize: targetSize, cornerRadius: cornerRadius,
                scale: scale, contentMode: contentMode)
        else { return nil }
        posters.store(poster, for: key)
        return poster
    }
}
#endif
