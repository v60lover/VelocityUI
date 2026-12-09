// TextureGIFImage.swift

@preconcurrency import AsyncDisplayKit
import ImageIO
import UIKit

/// Minimal `ASAnimatedImageProtocol` for the Texture video feed. The vendored Texture is built
/// without PINRemoteImage, which is where Texture's own animated-image class lives, so without
/// this `ASImageNode.animatedImage` has nothing to play.
///
/// Every frame is decoded into a bitmap on a background queue before `playbackReady` flips, so
/// `ASImageNode`'s main-thread display link only hands out ready `CGImage`s (as PINRemoteImage's
/// cached animated image does). Frames stay resident until the owning cell drops this object.
///
/// @unchecked Sendable: `frames`, `durations` and `ready` are written once on the main queue
/// after decoding and only read on the main thread by `ASImageNode` afterwards.
final class TextureGIFImage: NSObject, ASAnimatedImageProtocol, @unchecked Sendable {
    private var frames: [CGImage] = []
    private var durations: [CFTimeInterval] = []
    private var ready = false

    var playbackReadyCallback: () -> Void = {}
    var coverImageReadyCallback: (UIImage) -> Void = { _ in }

    private static let decodeQueue = DispatchQueue(label: "TextureGIFImage.decode", qos: .userInitiated, attributes: .concurrent)

    init(data: Data) {
        super.init()
        Self.decodeQueue.async { [weak self] in
            let (frames, durations) = Self.decode(data)
            DispatchQueue.main.async {
                guard let self, !frames.isEmpty else { return }
                self.frames = frames
                self.durations = durations
                self.ready = true
                self.coverImageReadyCallback(UIImage(cgImage: frames[0]))
                self.playbackReadyCallback()
            }
        }
    }

    // MARK: - ASAnimatedImageProtocol

    var coverImage: UIImage { frames.first.map { UIImage(cgImage: $0) } ?? UIImage() }
    var coverImageReady: Bool { ready }
    var totalDuration: CFTimeInterval { durations.reduce(0, +) }
    var frameInterval: UInt { 1 }
    var loopCount: Int { 0 }
    var frameCount: Int { frames.count }
    var playbackReady: Bool { ready }
    /// Texture declares this nonnull, so Swift cannot return nil. Texture 3.x never reads it.
    var error: Error { Self.noError }
    private static let noError = NSError(domain: "TextureGIFImage", code: 0)

    func image(at index: UInt) -> Unmanaged<CGImage> {
        Unmanaged.passUnretained(frames[Int(index) % frames.count])
    }

    func duration(at index: UInt) -> CFTimeInterval {
        durations[Int(index) % durations.count]
    }

    func clearAnimatedImageCache() {}

    // MARK: - Decode

    private static func decode(_ data: Data) -> ([CGImage], [CFTimeInterval]) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return ([], []) }
        var frames: [CGImage] = []
        var durations: [CFTimeInterval] = []
        for i in 0..<CGImageSourceGetCount(source) {
            guard let raw = CGImageSourceCreateImageAtIndex(source, i, nil), let decoded = forceDecode(raw) else { continue }
            frames.append(decoded)
            durations.append(frameDuration(source, index: i))
        }
        return (frames, durations)
    }

    private static func frameDuration(_ source: CGImageSource, index: Int) -> CFTimeInterval {
        let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
        return delay > 0.011 ? delay : 0.1
    }

    /// Draws into a BGRA premultiplied bitmap so the display link never pays for lazy decoding.
    private static func forceDecode(_ image: CGImage) -> CGImage? {
        guard let ctx = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }
}
