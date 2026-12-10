// LivePosterCache.swift

#if canImport(UIKit)
import CoreGraphics
import Foundation

/// Posters of live layers, drawn off main and kept under a byte budget. Same-key requests that
/// overlap share one draw.
@MainActor
final class LivePosterCache {
    struct Key: Hashable, Sendable {
        // Wraps a Sendable `LiveLayerContent`; AnyHashable itself is not marked Sendable.
        nonisolated(unsafe) let content: AnyHashable
        let progress: Double
        let pixelWidth: Int
        let pixelHeight: Int
    }

    private final class KeyBox: NSObject {
        let key: Key
        init(_ key: Key) { self.key = key }
        override var hash: Int { key.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? KeyBox)?.key == key }
    }

    private final class ImageBox {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    // Set once in the nonisolated init, read only on main afterwards; NSCache is thread-safe anyway.
    nonisolated(unsafe) private let images: NSCache<KeyBox, ImageBox>
    private var waiters: [Key: [@MainActor (CGImage?) -> Void]] = [:]
    private(set) var drawCount = 0

    nonisolated init(byteLimit: Int = 16 * 1024 * 1024) {
        let images = NSCache<KeyBox, ImageBox>()
        images.totalCostLimit = byteLimit
        self.images = images
    }

    static func key(for descriptor: LiveLayerDescriptor, scale: CGFloat) -> Key {
        Key(
            content: AnyHashable(descriptor.content), progress: restingProgress(descriptor.playback),
            pixelWidth: pixelLength(descriptor.size.width, scale: scale),
            pixelHeight: pixelLength(descriptor.size.height, scale: scale))
    }

    /// `.once` rests on its final frame (played or not), `.loop` on its first.
    static func restingProgress(_ playback: LivePlayback) -> Double {
        playback == .once ? 1 : 0
    }

    func cached(_ key: Key) -> CGImage? {
        images.object(forKey: KeyBox(key))?.image
    }

    /// Draws the poster off main and hands it to `deliver` on main; nil when the content draws none.
    func request(
        _ key: Key, descriptor: LiveLayerDescriptor, scale: CGFloat,
        deliver: @escaping @MainActor (CGImage?) -> Void
    ) {
        if let image = cached(key) { return deliver(image) }
        if waiters[key] != nil {
            waiters[key]?.append(deliver)
            return
        }
        waiters[key] = [deliver]
        drawCount += 1
        let content = descriptor.content
        let size = descriptor.size
        let progress = key.progress
        Task.detached(priority: .userInitiated) { [weak self] in
            let image = content.poster(progress: progress, size: size, scale: scale).flatMap {
                normaliseAndRound($0, targetSize: size, cornerRadius: 0, scale: scale)
            }
            await self?.finish(key, image: image)
        }
    }

    private func finish(_ key: Key, image: CGImage?) {
        if let image {
            images.setObject(ImageBox(image), forKey: KeyBox(key), cost: image.bytesPerRow * image.height)
        }
        for deliver in waiters.removeValue(forKey: key) ?? [] { deliver(image) }
    }
}
#endif
