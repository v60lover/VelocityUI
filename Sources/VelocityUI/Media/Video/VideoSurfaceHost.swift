// VideoSurfaceHost.swift

#if canImport(UIKit)
import AVFoundation

/// The cell-side surface a video plays into. The controller owns the `AVPlayerLayer`; the host
/// only places it (layer order and frame are the host's job) and reacts to readiness.
@MainActor
protocol VideoSurfaceHost: AnyObject {
    /// Add `layer` to the host, below any poster layer.
    func installPlayerLayer(_ layer: AVPlayerLayer)
    /// Remove `layer`; the poster should be shown again.
    func removePlayerLayer(_ layer: AVPlayerLayer)
    /// First frame is ready on `layer`; the poster can be hidden.
    func playerLayerDidBecomeReady(_ layer: AVPlayerLayer)
    /// The player is about to be taken away: show `image` (its current frame) in place of it.
    func showFrozenFrame(_ image: CGImage)
}
#endif
