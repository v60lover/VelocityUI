// LiveCellHost.swift

#if canImport(UIKit)
import UIKit

/// The layer subtree of one live fragment, owned by its cell and recycled with it.
/// Order, bottom to top: the controller's live layer (while playing), the poster.
@MainActor
final class LiveCellHost: LiveSurfaceHost {
    let container: CALayer
    let posterLayer = CALayer()
    private(set) var descriptor: LiveLayerDescriptor
    private(set) var size: CGSize = .zero
    /// Key this host is registered under with the controller; nil when not registered.
    var registeredKey: BlockKey?
    /// Set when the controller has not seen the current descriptor yet.
    var needsRegister = true
    /// The poster this slot should show; a late delivery for another key is ignored.
    private(set) var posterKey: LivePosterCache.Key?
    private(set) weak var liveLayer: CALayer?

    init(container: CALayer, descriptor: LiveLayerDescriptor) {
        self.container = container
        self.descriptor = descriptor
        posterLayer.actions = [
            "contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "hidden": NSNull(),
        ]
        container.addSublayer(posterLayer)
    }

    func update(descriptor next: LiveLayerDescriptor, size newSize: CGSize) {
        if next.appearanceHash != descriptor.appearanceHash || newSize != size { needsRegister = true }
        descriptor = next
        size = newSize
        let bounds = CGRect(origin: .zero, size: newSize)
        withoutActions {
            if posterLayer.frame != bounds { posterLayer.frame = bounds }
        }
    }

    /// Points the slot at a poster. A different key clears the old pixels so another content's
    /// frame never shows; the same key keeps what is on screen.
    func expectPoster(_ key: LivePosterCache.Key) {
        guard key != posterKey else { return }
        posterKey = key
        withoutActions { posterLayer.contents = nil }
    }

    func setPoster(_ image: CGImage?, for key: LivePosterCache.Key) {
        guard key == posterKey else { return }
        withoutActions { posterLayer.contents = image }
    }

    var hasPoster: Bool { posterLayer.contents != nil }
    var showsLiveLayer: Bool { liveLayer.map { !$0.isHidden } ?? false }

    /// Cross-item rebind: the previous item's poster must never show for the new one.
    func resetForNewItem() {
        posterKey = nil
        needsRegister = true
        withoutActions {
            posterLayer.contents = nil
            posterLayer.isHidden = false
        }
    }

    func removeLayers() {
        withoutActions { posterLayer.removeFromSuperlayer() }
    }

    // MARK: - LiveSurfaceHost

    func installLiveLayer(_ layer: CALayer) {
        withoutActions {
            layer.frame = CGRect(origin: .zero, size: size)
            container.insertSublayer(layer, below: posterLayer)
            posterLayer.isHidden = true
        }
        liveLayer = layer
    }

    func detachLiveLayer(_ layer: CALayer) {
        withoutActions {
            layer.isHidden = true
            posterLayer.isHidden = false
        }
        if liveLayer === layer { liveLayer = nil }
    }

    private func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}
#endif
