// GIFCellHost.swift

#if canImport(UIKit)
import UIKit

/// The layer subtree of one GIF fragment, owned by its cell and recycled with it.
/// Order, bottom to top: slot background, frame layer. The frame layer shows the placeholder
/// poster first, then every frame the driver hands over.
@MainActor
final class GIFCellHost: GIFSurfaceHost {
    let container: CALayer
    let backgroundLayer = CALayer()
    let frameLayer = CALayer()
    private(set) var descriptor: GIFDescriptor
    private(set) var size: CGSize = .zero
    /// Key this host is registered under with the driver; nil when not registered.
    var registeredKey: BlockKey?
    /// Set when the driver has not seen the current descriptor or size yet.
    var needsRegister = true
    /// True once the driver has shown a frame; the placeholder must not cover it again.
    private(set) var showsFrame = false
    private var backgroundRadius: CGFloat = -1

    init(container: CALayer, descriptor: GIFDescriptor) {
        self.container = container
        self.descriptor = descriptor
        let off: [String: any CAAction] = [
            "contents": NSNull(), "bounds": NSNull(), "position": NSNull(),
            "backgroundColor": NSNull(), "contentsCenter": NSNull(), "contentsGravity": NSNull(),
        ]
        backgroundLayer.actions = off
        frameLayer.actions = off
        container.addSublayer(backgroundLayer)
        container.addSublayer(frameLayer)
    }

    /// A new URL clears the old animation's pixels, so the placeholder of the new one shows.
    func update(descriptor next: GIFDescriptor, size newSize: CGSize) {
        if next.url != descriptor.url { clearFrame() }
        if newSize != size || Self.playbackDiffers(descriptor, next) { needsRegister = true }
        descriptor = next
        size = newSize
        let bounds = CGRect(origin: .zero, size: newSize)
        withoutActions {
            if backgroundLayer.frame != bounds { backgroundLayer.frame = bounds }
            if frameLayer.frame != bounds { frameLayer.frame = bounds }
            if backgroundRadius != next.cornerRadius {
                backgroundRadius = next.cornerRadius
                MediaSlotBackground.apply(to: backgroundLayer, radius: next.cornerRadius)
            }
        }
    }

    /// Fields the driver reads at register time. Same-URL appearance changes keep the player.
    private static func playbackDiffers(_ a: GIFDescriptor, _ b: GIFDescriptor) -> Bool {
        a.url != b.url || a.contentMode != b.contentMode || a.cornerRadius != b.cornerRadius
            || a.autoplay != b.autoplay || a.loopCount != b.loopCount
    }

    var hasContents: Bool { frameLayer.contents != nil }

    /// Placeholder paint; ignored once a real frame is on screen.
    func setPoster(_ image: CGImage) {
        guard !showsFrame else { return }
        withoutActions { frameLayer.contents = image }
    }

    /// Cross-item rebind: the previous item's frame must never show for the new one.
    func clearFrame() {
        showsFrame = false
        withoutActions { frameLayer.contents = nil }
    }

    func removeLayers() {
        withoutActions {
            backgroundLayer.removeFromSuperlayer()
            frameLayer.removeFromSuperlayer()
        }
    }

    // MARK: - GIFSurfaceHost

    func showGIFFrame(_ image: CGImage) {
        showsFrame = true
        frameLayer.contents = image
    }

    private func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}
#endif
