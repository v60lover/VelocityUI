// GIFSurfaceHost.swift

#if canImport(UIKit)
import CoreGraphics
import UIKit

/// The cell-side surface a GIF plays into. The host owns its layer and poster; the driver only
/// hands it frames, already inside a transaction with implicit animations disabled.
@MainActor
protocol GIFSurfaceHost: AnyObject {
    /// Show `image` (BGRA8888, rounded at decode). Called only when the shown frame changes.
    func showGIFFrame(_ image: CGImage)
}

/// System switches the driver reads. Injected so tests can flip them.
struct GIFPlaybackSignals {
    var isReduceMotionEnabled: @MainActor () -> Bool

    static var system: GIFPlaybackSignals {
        GIFPlaybackSignals { UIAccessibility.isReduceMotionEnabled }
    }
}
#endif
