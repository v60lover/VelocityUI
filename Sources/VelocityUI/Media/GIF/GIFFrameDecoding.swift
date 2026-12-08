// GIFFrameDecoding.swift

#if canImport(UIKit)
import CoreGraphics
import Foundation
import ImageIO

/// What a player needs to schedule playback. Crosses to the main-actor driver.
public struct GIFInfo: Sendable, Equatable {
    public let frameCount: Int
    /// Per-frame display time in seconds, after the tiny-delay rule.
    public let delays: [TimeInterval]
    /// Total plays, as ImageIO reports them: 0 = forever. A NETSCAPE repeat count of N reads as
    /// N + 1; a GIF without a loop extension plays once (1).
    public let loopCount: Int
    /// Frames this player's ring holds at most (before memory-pressure and visibility limits).
    public let ringCapacity: Int

    /// A single-frame GIF is a static image: no player clock needed.
    public var isAnimated: Bool { frameCount > 1 }
}

/// Browser rule: `UnclampedDelayTime ?? DelayTime ?? 0.1`, then anything `<= 0.01 s` plays at 0.1 s.
nonisolated func gifFrameDelay(_ frameProperties: [CFString: Any]?) -> TimeInterval {
    let gif = frameProperties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
    let raw = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue
        ?? (gif?[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue
        ?? 0.1
    return raw <= 0.01 ? 0.1 : raw
}

/// Size, place and rounding of one player's frames. Equality uses integer pixels, like `ImageCacheKey`.
struct GIFFrameSpec: Sendable, Equatable {
    let url: URL
    let targetSize: CGSize
    let contentMode: VContentMode
    let cornerRadius: CGFloat
    let scale: CGFloat

    var pixelWidth: Int { pixelLength(targetSize.width, scale: scale) }
    var pixelHeight: Int { pixelLength(targetSize.height, scale: scale) }
    var frameBytes: Int { gifFrameBytes(pixelWidth: pixelWidth, pixelHeight: pixelHeight) }

    static func == (a: GIFFrameSpec, b: GIFFrameSpec) -> Bool {
        a.url == b.url && a.contentMode == b.contentMode
            && a.pixelWidth == b.pixelWidth && a.pixelHeight == b.pixelHeight
            && pixelLength(a.cornerRadius, scale: a.scale) == pixelLength(b.cornerRadius, scale: b.scale)
    }
}

/// One player's `CGImageSource`. `@unchecked Sendable`: every use of `source` goes through `lock`,
/// so ImageIO never decodes from one source on two threads at once.
final class GIFFrameSource: @unchecked Sendable {
    private let source: CGImageSource
    private let lock = NSLock()
    let frameCount: Int
    /// Longest-side bound for `CGImageSourceCreateThumbnailAtIndex`.
    let maxPixel: Int

    /// Nil when `data` is not a decodable image or has no frames.
    init?(data: Data, spec: GIFFrameSpec) {
        let opts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithData(data as CFData, opts) else { return nil }
        let count = CGImageSourceGetCount(src)
        guard count > 0 else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let slot = CGSize(width: spec.pixelWidth, height: spec.pixelHeight)
        if let w = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
           let h = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, w > 0, h > 0 {
            let canvas = orientedSize(CGSize(width: w, height: h), props: props)
            maxPixel = thumbnailMaxPixel(source: canvas, slotPixels: slot, mode: spec.contentMode)
        } else {
            maxPixel = max(1, Int(max(slot.width, slot.height)))
        }
        source = src
        frameCount = count
    }

    /// Reads delays and loop count for `budget`'s ring sizing of a `frameBytes` frame.
    func info(budget: GIFMemoryBudget, frameBytes: Int) -> GIFInfo {
        lock.lock()
        defer { lock.unlock() }
        let delays = (0..<frameCount).map {
            gifFrameDelay(CGImageSourceCopyPropertiesAtIndex(source, $0, nil) as? [CFString: Any])
        }
        let container = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let gif = container?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let loops = (gif?[kCGImagePropertyGIFLoopCount] as? NSNumber)?.intValue ?? 1
        return GIFInfo(
            frameCount: frameCount,
            delays: delays,
            loopCount: max(0, loops),
            ringCapacity: budget.ringCapacity(frameBytes: frameBytes, frameCount: frameCount)
        )
    }

    /// Decodes frame `index` (composed by ImageIO) and redraws it into a fresh BGRA8888 premultiplied
    /// bitmap with the rounded clip. Always redraws, so the result never holds the source alive.
    func decodeFrame(_ index: Int, spec: GIFFrameSpec) -> CGImage? {
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceShouldCache: false,
        ]
        lock.lock()
        let thumb = CGImageSourceCreateThumbnailAtIndex(source, index, opts as CFDictionary)
        lock.unlock()
        guard let thumb else { return nil }
        return normaliseAndRound(
            thumb,
            targetSize: spec.targetSize,
            cornerRadius: spec.cornerRadius,
            scale: spec.scale,
            contentMode: spec.contentMode,
            forceRedraw: true
        )
    }

    /// Drops ImageIO's own per-frame caches (memory warning).
    func removeCaches() {
        lock.lock()
        defer { lock.unlock() }
        for i in 0..<frameCount { CGImageSourceRemoveCacheAtIndex(source, i) }
    }
}
#endif
