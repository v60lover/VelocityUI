// VideoPlaybackConfiguration.swift

#if canImport(UIKit)
import QuartzCore
import UIKit

/// Tunables of the controller's attach/play/evict policy. All defaults are the approved values.
struct VideoPlaybackConfiguration: Sendable {
    /// Visible fraction needed (for `attachDwell`) before a player is attached.
    var attachThreshold: Double = 0.2
    var attachDwell: TimeInterval = 0.15
    /// Pause only below `autoplayThreshold - pauseHysteresis`.
    var pauseHysteresis: Double = 0.15
    /// A newcomer must beat the eviction victim's visibility by this much.
    var swapMargin: Double = 0.1
    /// A just-attached player is not evicted for this long (unless it left the screen).
    var minAttachHold: TimeInterval = 1.0
}

/// Reads the system switches that forbid autoplay. Injected so tests can flip them.
struct VideoPlaybackSignals {
    var isAutoplayAllowed: @MainActor () -> Bool

    static var system: VideoPlaybackSignals {
        VideoPlaybackSignals {
            UIAccessibility.isVideoAutoplayEnabled && !ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
}

/// What drives `commit()`.
enum VideoCommitScheduling {
    /// A display link that runs only while work is pending.
    case displayLink
    /// Tests call `commit()` themselves.
    case manual
}
#endif
