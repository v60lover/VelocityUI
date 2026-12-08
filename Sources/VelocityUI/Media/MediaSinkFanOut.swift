// MediaSinkFanOut.swift

#if canImport(UIKit)
import Foundation

/// Forwards every sink call to each receiver in order, so video and GIF playback share one
/// visibility stream from the scroll path.
@MainActor
public final class MediaSinkFanOut: MediaVisibilitySink {
    public let receivers: [any MediaVisibilitySink]

    public nonisolated init(_ receivers: [any MediaVisibilitySink]) {
        self.receivers = receivers
    }

    public func mediaDidMount(_ key: BlockKey, kind: MediaKind) {
        for r in receivers { r.mediaDidMount(key, kind: kind) }
    }

    public func mediaDidUnmount(_ key: BlockKey) {
        for r in receivers { r.mediaDidUnmount(key) }
    }

    public func mediaVisibilityDidChange(_ key: BlockKey, bucket: Int) {
        for r in receivers { r.mediaVisibilityDidChange(key, bucket: bucket) }
    }

    public func mediaAppDidEnterBackground() {
        for r in receivers { r.mediaAppDidEnterBackground() }
    }

    public func mediaAppWillEnterForeground() {
        for r in receivers { r.mediaAppWillEnterForeground() }
    }

    public func mediaDidReceiveMemoryWarning() {
        for r in receivers { r.mediaDidReceiveMemoryWarning() }
    }
}
#endif
