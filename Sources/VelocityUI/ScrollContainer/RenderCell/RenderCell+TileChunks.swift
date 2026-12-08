// RenderCell+TileChunks.swift

#if canImport(UIKit)
import UIKit

extension RenderCell {
    /// Reconciles `tileChunkSublayers[identity]` to exactly `chunks.count` layers, stacked
    /// top-to-bottom starting at `origin`, each sized to its own chunk's image (no
    /// stretch). Creates/prunes layers by count. A chunk's layer is left
    /// untouched when neither its image identity nor its geometry changed, so the MainActor cost
    /// is bounded by the chunks that changed, not by `chunks.count`.
    func reconcileChunkLayers(identity: LayerIdentity, chunks: [TileChunk], into container: CALayer, origin: CGPoint) {
        var layers = tileChunkSublayers[identity] ?? []
        while layers.count < chunks.count {
            let l = CALayer()
            l.masksToBounds = false
            l.cornerRadius = 0
            container.addSublayer(l)
            layers.append(l)
        }
        while layers.count > chunks.count {
            layers.removeLast().removeFromSuperlayer()
        }

        var y = origin.y
        for (index, chunk) in chunks.enumerated() {
            let l = layers[index]
            let frame = CGRect(origin: CGPoint(x: origin.x, y: y), size: chunk.size)
            // `contents as? CGImage` always succeeds for any CF-bridged Any -- CFGetTypeID is the
            // correct way to check a CF type identity before the cast (mirrors the same pattern in
            // `RenderCell+TestHooks.swift`'s `_debugPaintedBitmaps`).
            let currentImage: CGImage? = {
                guard let contents = l.contents else { return nil }
                let cf = contents as CFTypeRef
                guard CFGetTypeID(cf) == CGImage.typeID else { return nil }
                return (cf as! CGImage)
            }()
            let contentsUnchanged = currentImage === chunk.image
            if !contentsUnchanged || l.frame != frame {
                l.contents = chunk.image
                l.frame = frame
                l.backgroundColor = nil
            }
            y += chunk.size.height
        }

        if layers.isEmpty {
            tileChunkSublayers.removeValue(forKey: identity)
        } else {
            tileChunkSublayers[identity] = layers
        }
    }
}
#endif
