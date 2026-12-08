// AsyncVideoNode.swift

import Foundation
import CoreGraphics

/// When a video starts playing on its own.
public enum VideoAutoplay: Sendable, Hashable {
    /// Never starts by itself.
    case never
    /// Starts once at least `threshold` (0...1, clamped) of the video is visible.
    case onVisible(threshold: CGFloat = 0.6)

    /// nil for `.never`, else the clamped visible fraction.
    var threshold: CGFloat? {
        switch self {
        case .never: nil
        case .onVisible(let t): min(max(t, 0), 1)
        }
    }
}

/// Flattened form of `AsyncVideoNode`. Carries values only; playback lives in `VideoController`.
public struct VideoDescriptor: Sendable {
    public let url: URL?
    public let autoplayThreshold: CGFloat?  // nil = never, 0.0–1.0 = onVisible
    public let muted: Bool
    public let loopEnabled: Bool
    public let layoutHash: Int
    public let appearanceHash: Int
    public let posterURL: URL?
    public let aspectRatio: CGFloat?
    public let contentMode: Int  // raw VContentMode
    /// Applied to the AVPlayerLayer only (documented exception to the no-cornerRadius rule).
    public let cornerRadius: CGFloat
    public let thumbnailData: Data?
    public let blurHash: String?

    public init(
        url: URL?,
        autoplayThreshold: CGFloat?,
        muted: Bool,
        loopEnabled: Bool,
        layoutHash: Int,
        appearanceHash: Int,
        posterURL: URL? = nil,
        aspectRatio: CGFloat? = nil,
        contentMode: Int = VContentMode.fit.rawValue,
        cornerRadius: CGFloat = 0,
        thumbnailData: Data? = nil,
        blurHash: String? = nil
    ) {
        self.url = url
        self.autoplayThreshold = autoplayThreshold
        self.muted = muted
        self.loopEnabled = loopEnabled
        self.layoutHash = layoutHash
        self.appearanceHash = appearanceHash
        self.posterURL = posterURL
        self.aspectRatio = aspectRatio
        self.contentMode = contentMode
        self.cornerRadius = cornerRadius
        self.thumbnailData = thumbnailData
        self.blurHash = blurHash
    }
}

/// An inline video. Sized like `AsyncImageNode`: `width / aspectRatio`, or square if none.
///
/// - Pass `aspectRatio` and `posterURL`. Without the ratio the row is square; without the
///   poster the cell shows `thumbnailData`/`blurHash` or an empty slot until the first frame.
/// - Prefer HLS or fast-start mp4 (moov atom first). Other files start slowly.
/// - Audio: videos are muted by default, so feeds never blare. `.muted(false)` is opt-in.
/// - An unplayable URL leaves the poster on screen; it never shows an error or a black frame.
/// - Scroll-safe: players come from a small per-feed pool and are attached only near the viewport.
public struct AsyncVideoNode: RenderNode {
    public let url: URL?
    public let posterURL: URL?
    public let aspectRatio: CGFloat?
    public let contentMode: VContentMode
    public private(set) var cornerRadius: CGFloat
    public let thumbnailData: Data?
    public let blurHash: String?
    public private(set) var autoplay: VideoAutoplay
    public private(set) var muted: Bool
    public private(set) var loop: Bool

    /// Defaults: `.never` autoplay, muted, no loop, no rounding.
    public init(
        url: URL?,
        posterURL: URL? = nil,
        aspectRatio: CGFloat? = nil,
        contentMode: VContentMode = .fit,
        cornerRadius: CGFloat = 0,
        thumbnailData: Data? = nil,
        blurHash: String? = nil
    ) {
        self.url = url
        self.posterURL = posterURL
        self.aspectRatio = aspectRatio
        self.contentMode = contentMode
        self.cornerRadius = cornerRadius
        self.thumbnailData = thumbnailData
        self.blurHash = blurHash
        self.autoplay = .never
        self.muted = true
        self.loop = false
    }

    /// Geometry only: url, aspectRatio, contentMode.
    public var layoutHash: Int {
        var h = Hasher()
        h.combine(url)
        h.combine(aspectRatio)
        h.combine(contentMode)
        return h.finalize()
    }

    /// Paint and playback policy: poster, placeholders, cornerRadius, autoplay, muted, loop.
    public var appearanceHash: Int {
        var h = Hasher()
        h.combine(posterURL)
        h.combine(cornerRadius)
        h.combine(thumbnailData)
        h.combine(blurHash)
        h.combine(autoplay)
        h.combine(muted)
        h.combine(loop)
        return h.finalize()
    }

    public func autoplay(_ mode: VideoAutoplay) -> AsyncVideoNode {
        var c = self
        c.autoplay = mode
        return c
    }

    public func muted(_ isMuted: Bool) -> AsyncVideoNode {
        var c = self
        c.muted = isMuted
        return c
    }

    public func loop(_ isLooping: Bool) -> AsyncVideoNode {
        var c = self
        c.loop = isLooping
        return c
    }

    /// Rounds the player layer only. Appearance-only.
    public func cornerRadius(_ radius: CGFloat) -> AsyncVideoNode {
        var c = self
        c.cornerRadius = radius
        return c
    }
}
