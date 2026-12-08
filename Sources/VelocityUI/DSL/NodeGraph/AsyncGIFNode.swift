// AsyncGIFNode.swift

import Foundation
import CoreGraphics

/// Flattened form of `AsyncGIFNode`. Carries values only; decoding and playback live elsewhere.
public struct GIFDescriptor: Sendable {
    public let url: URL?
    public let loopCount: Int  // 0 = forever
    public let autoplay: Bool
    public let layoutHash: Int
    public let appearanceHash: Int
    public let aspectRatio: CGFloat?
    public let contentMode: Int  // raw VContentMode
    public let cornerRadius: CGFloat
    public let thumbnailData: Data?
    public let blurHash: String?

    public init(
        url: URL?,
        loopCount: Int,
        autoplay: Bool,
        layoutHash: Int,
        appearanceHash: Int,
        aspectRatio: CGFloat? = nil,
        contentMode: Int = VContentMode.fit.rawValue,
        cornerRadius: CGFloat = 0,
        thumbnailData: Data? = nil,
        blurHash: String? = nil
    ) {
        self.url = url
        self.loopCount = loopCount
        self.autoplay = autoplay
        self.layoutHash = layoutHash
        self.appearanceHash = appearanceHash
        self.aspectRatio = aspectRatio
        self.contentMode = contentMode
        self.cornerRadius = cornerRadius
        self.thumbnailData = thumbnailData
        self.blurHash = blurHash
    }
}

/// An inline animated GIF. Sized like `AsyncImageNode`: `width / aspectRatio`, or square if none.
///
/// - Pass `aspectRatio` when you know it; the row then has its final height before any bytes load.
/// - First paint is `thumbnailData`, else `blurHash`, else an empty slot; then frame 0 as a still,
///   then the animation once the cell is visible.
/// - A bad URL or non-GIF bytes leave the placeholder (or a static first frame) on screen. No error UI.
/// - Scroll-safe: only GIFs near the viewport decode frames; frames are rounded at decode time.
public struct AsyncGIFNode: RenderNode {
    public let url: URL?
    public let aspectRatio: CGFloat?
    public let contentMode: VContentMode
    public let cornerRadius: CGFloat
    public let thumbnailData: Data?
    public let blurHash: String?
    public private(set) var autoplay: Bool
    public private(set) var loopCount: Int

    /// Defaults: autoplay on, loop forever, no rounding.
    public init(
        url: URL?,
        aspectRatio: CGFloat? = nil,
        contentMode: VContentMode = .fit,
        cornerRadius: CGFloat = 0,
        thumbnailData: Data? = nil,
        blurHash: String? = nil
    ) {
        self.url = url
        self.aspectRatio = aspectRatio
        self.contentMode = contentMode
        self.cornerRadius = cornerRadius
        self.thumbnailData = thumbnailData
        self.blurHash = blurHash
        self.autoplay = true
        self.loopCount = 0
    }

    /// Geometry only: url, aspectRatio, contentMode.
    public var layoutHash: Int {
        var h = Hasher()
        h.combine(url)
        h.combine(aspectRatio)
        h.combine(contentMode)
        return h.finalize()
    }

    /// Paint and playback policy: cornerRadius, placeholders, autoplay, loopCount.
    public var appearanceHash: Int {
        var h = Hasher()
        h.combine(cornerRadius)
        h.combine(thumbnailData)
        h.combine(blurHash)
        h.combine(autoplay)
        h.combine(loopCount)
        return h.finalize()
    }

    /// `false` shows frame 0 as a still until the host starts playback. Appearance-only.
    public func autoplay(_ isOn: Bool) -> AsyncGIFNode {
        var c = self
        c.autoplay = isOn
        return c
    }

    /// Number of plays; 0 loops forever. Negative values are treated as 0. Appearance-only.
    public func loopCount(_ count: Int) -> AsyncGIFNode {
        var c = self
        c.loopCount = max(count, 0)
        return c
    }
}
