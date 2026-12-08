// VideoCellHost.swift

#if canImport(UIKit)
import AVFoundation
import UIKit

/// The layer subtree of one video fragment, owned by its cell and recycled with it.
/// Order, bottom to top: background, player layer (added at attach), poster.
@MainActor
final class VideoCellHost: VideoSurfaceHost {
    let container: CALayer
    let backgroundLayer = CALayer()
    let posterLayer = CALayer()
    private(set) var descriptor: VideoDescriptor
    private(set) var size: CGSize = .zero
    /// Key this host is registered under with the controller; nil when not registered.
    var registeredKey: BlockKey?
    private(set) var isPlayerReady = false
    private(set) weak var playerLayer: AVPlayerLayer?
    private var backgroundRadius: CGFloat = -1
    /// The poster layer holds the last played frame; a first-frame poster must not replace it.
    private var showsFrozenFrame = false

    init(container: CALayer, descriptor: VideoDescriptor) {
        self.container = container
        self.descriptor = descriptor
        let off: [String: any CAAction] = [
            "contents": NSNull(), "opacity": NSNull(), "bounds": NSNull(), "position": NSNull(),
            "hidden": NSNull(), "backgroundColor": NSNull(), "contentsCenter": NSNull(),
        ]
        backgroundLayer.actions = off
        posterLayer.actions = off
        container.addSublayer(backgroundLayer)
        container.addSublayer(posterLayer)
    }

    /// True when `next` differs in anything the controller copies at register or attach time.
    func needsReregister(for next: VideoDescriptor) -> Bool {
        descriptor.url != next.url || descriptor.muted != next.muted
            || descriptor.loopEnabled != next.loopEnabled
            || descriptor.autoplayThreshold != next.autoplayThreshold
            || descriptor.cornerRadius != next.cornerRadius || descriptor.contentMode != next.contentMode
    }

    func update(descriptor next: VideoDescriptor, size newSize: CGSize) {
        if next.url != descriptor.url { showsFrozenFrame = false }
        descriptor = next
        size = newSize
        let bounds = CGRect(origin: .zero, size: newSize)
        withoutActions {
            if backgroundLayer.frame != bounds { backgroundLayer.frame = bounds }
            if posterLayer.frame != bounds { posterLayer.frame = bounds }
            if let playerLayer, playerLayer.frame != bounds { playerLayer.frame = bounds }
            applyBackground(radius: next.cornerRadius)
        }
    }

    func setPoster(_ image: CGImage?) {
        guard !showsFrozenFrame else { return }
        withoutActions { posterLayer.contents = image }
    }

    var hasPoster: Bool { posterLayer.contents != nil }
    var isPosterVisible: Bool { posterLayer.opacity > 0 }

    /// Drops the previous item's poster and any player layer; the poster is shown again.
    func resetForNewItem() {
        showsFrozenFrame = false
        withoutActions {
            posterLayer.contents = nil
            posterLayer.opacity = 1
            playerLayer?.removeFromSuperlayer()
        }
        playerLayer = nil
        isPlayerReady = false
    }

    /// Controller let go of the player; show the poster and keep its pixels.
    func releasePlayer() {
        withoutActions {
            posterLayer.opacity = 1
            playerLayer?.removeFromSuperlayer()
        }
        playerLayer = nil
        isPlayerReady = false
    }

    func removeLayers() {
        releasePlayer()
        withoutActions {
            backgroundLayer.removeFromSuperlayer()
            posterLayer.removeFromSuperlayer()
        }
    }

    // MARK: - VideoSurfaceHost

    func installPlayerLayer(_ layer: AVPlayerLayer) {
        withoutActions {
            layer.frame = CGRect(origin: .zero, size: size)
            container.insertSublayer(layer, below: posterLayer)
            posterLayer.opacity = 1
        }
        playerLayer = layer
        isPlayerReady = false
    }

    func removePlayerLayer(_ layer: AVPlayerLayer) {
        withoutActions {
            posterLayer.opacity = 1
            layer.removeFromSuperlayer()
        }
        if playerLayer === layer { playerLayer = nil }
        isPlayerReady = false
    }

    func playerLayerDidBecomeReady(_ layer: AVPlayerLayer) {
        guard playerLayer === layer else { return }
        isPlayerReady = true
        withoutActions { posterLayer.opacity = 0 }
    }

    func showFrozenFrame(_ image: CGImage) {
        showsFrozenFrame = true
        withoutActions {
            posterLayer.contents = image
            posterLayer.opacity = 1
        }
    }

    // MARK: - Private

    private func applyBackground(radius: CGFloat) {
        guard radius != backgroundRadius else { return }
        backgroundRadius = radius
        if radius > 0 {
            let gray = VColorDescriptor(red: 0.9, green: 0.9, blue: 0.92, alpha: 1)
            backgroundLayer.backgroundColor = nil
            backgroundLayer.contents = rasterizeCodeBlockBackground(cornerRadius: radius, color: gray)
            backgroundLayer.contentsCenter = codeBlockBackgroundContentsCenter(cornerRadius: radius)
        } else {
            backgroundLayer.contents = nil
            backgroundLayer.backgroundColor = UIColor.systemGray5.cgColor
        }
    }

    private func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}
#endif
