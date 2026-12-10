// LiveSurfaceHost.swift

#if canImport(UIKit)
import QuartzCore

/// The cell-side slot a live layer plays in. The controller builds and owns the layer; the host
/// only places it under its poster and shows the poster again when the layer goes.
@MainActor
protocol LiveSurfaceHost: AnyObject {
    /// Add `layer` to the slot and hide the poster.
    func installLiveLayer(_ layer: CALayer)
    /// Hide `layer` right away and show the poster. The controller removes it from the tree
    /// later, one per frame, because removal of a large tree can spike.
    func detachLiveLayer(_ layer: CALayer)
}
#endif
