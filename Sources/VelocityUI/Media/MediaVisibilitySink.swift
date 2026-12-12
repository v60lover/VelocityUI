// MediaVisibilitySink.swift

#if canImport(UIKit)
import Foundation

/// Kind of animated media fragment a sink is told about.
@_spi(Diagnostics) public enum MediaKind: Sendable {
    case gif
    case video
    case live
}

/// Receives changes in what media is on screen. Called synchronously on the main actor from
/// the scroll path, so conformers must only record state here and do real work later.
///
/// Visibility is delivered as a bucket `0...10` (visible fraction in steps of 0.1), only when
/// it changes. Every mount is paired with exactly one unmount for the same `BlockKey`.
@MainActor
@_spi(Diagnostics) public protocol MediaVisibilitySink: AnyObject, Sendable {
    func mediaDidMount(_ key: BlockKey, kind: MediaKind)
    func mediaDidUnmount(_ key: BlockKey)
    func mediaVisibilityDidChange(_ key: BlockKey, bucket: Int)

    /// App entered the background: pause everything.
    func mediaAppDidEnterBackground()
    /// App is about to return to the foreground: resume what still qualifies.
    func mediaAppWillEnterForeground()
    /// System memory warning: drop whatever is not actively playing.
    func mediaDidReceiveMemoryWarning()
}

@_spi(Diagnostics) public extension MediaVisibilitySink {
    func mediaAppDidEnterBackground() {}
    func mediaAppWillEnterForeground() {}
    func mediaDidReceiveMemoryWarning() {}
}

/// Collaborators whose caches `MediaLifecycleObserver` drops on a memory warning.
@_spi(Diagnostics) public enum MediaEvictionTarget: Sendable {
    case gifActor
    case videoPreparation
    case imageActor
    case bitmapCache
}

/// Pure visibility math shared by the feed and shelf reporters.
enum MediaVisibilityMath {
    /// Area of `frame` inside every clip rect, over the area of `frame`. Zero for an empty frame.
    static func fraction(of frame: CGRect, clippedTo first: CGRect, _ second: CGRect? = nil) -> CGFloat {
        let area = frame.width * frame.height
        guard area > 0 else { return 0 }
        var visible = frame.intersection(first)
        if let second { visible = visible.intersection(second) }
        guard !visible.isNull else { return 0 }
        return max(0, visible.width * visible.height) / area
    }

    /// Gap in points between `frame` and `viewport` (the larger of the two axes); 0 when they touch.
    static func distance(of frame: CGRect, to viewport: CGRect) -> CGFloat {
        let dx = max(0, frame.minX - viewport.maxX, viewport.minX - frame.maxX)
        let dy = max(0, frame.minY - viewport.maxY, viewport.minY - frame.maxY)
        return max(dx, dy)
    }

    /// Floors to steps of 0.1; the epsilon keeps 0.3 from landing in bucket 2.
    static func bucket(for fraction: CGFloat) -> Int {
        min(10, max(0, Int(fraction * 10 + 1e-6)))
    }
}
#endif
