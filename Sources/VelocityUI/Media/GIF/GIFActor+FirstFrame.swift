// GIFActor+FirstFrame.swift

#if canImport(UIKit)
import CoreGraphics
import Foundation

extension GIFActor {
    /// Synchronous lookup of a first frame warmed by `prefetchFirstFrame`; nil on a miss.
    public nonisolated func cachedFirstFrame(
        for url: URL, targetSize: CGSize, scale: CGFloat,
        contentMode: VContentMode = .fit, cornerRadius: CGFloat = 0
    ) -> CGImage? {
        firstFrames.image(for: ImageCacheKey(
            url: url, targetSize: targetSize, contentMode: contentMode,
            cornerRadius: cornerRadius, scale: scale))
    }

    /// Decodes only frame 0 into a byte-bounded cache, so a GIF mounts showing it instead of a
    /// placeholder. Opens no player and keeps no bytes; playback still starts after mount.
    public func prefetchFirstFrame(
        for url: URL, targetSize: CGSize, scale: CGFloat,
        contentMode: VContentMode = .fit, cornerRadius: CGFloat = 0
    ) async {
        let spec = GIFFrameSpec(
            url: url, targetSize: targetSize, contentMode: contentMode, cornerRadius: cornerRadius, scale: scale)
        guard spec.pixelWidth > 0, spec.pixelHeight > 0 else { return }
        let key = ImageCacheKey(
            url: url, targetSize: targetSize, contentMode: contentMode, cornerRadius: cornerRadius, scale: scale)
        guard firstFrames.image(for: key) == nil else { return }
        guard let data = await fetchBytes(url), !Task.isCancelled,
              let source = GIFFrameSource(data: data, spec: spec) else { return }
        let id = UUID()
        do {
            try await decodeSemaphore.wait(id: id, priority: .ahead)
        } catch {
            return
        }
        guard !Task.isCancelled else {
            await decodeSemaphore.signal()
            return
        }
        let semaphore = decodeSemaphore
        let queue = prefetchQueue
        let image = await withCheckedContinuation { continuation in
            queue.async {
                let image = source.decodeFrame(0, spec: spec)
                Task { await semaphore.signal() }
                continuation.resume(returning: image)
            }
        }
        if let image { firstFrames.store(image, for: key) }
    }
}
#endif
