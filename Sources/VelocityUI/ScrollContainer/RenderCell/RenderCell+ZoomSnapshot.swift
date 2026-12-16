// RenderCell+ZoomSnapshot.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

extension RenderCell {

    /// The image shown by the largest image, GIF or video fragment among `fragments`, read from
    /// the layers already on screen. GIF frames and video posters live on a host sublayer, so
    /// each fragment's layer is searched depth-first. A fragment whose layer holds no image yet
    /// is skipped in favor of the next largest.
    func zoomSnapshot(fragments: [Fragment]) -> CGImage? {
        var best: (area: CGFloat, image: CGImage)?
        for fragment in fragments {
            switch fragment.content {
            case .image, .gif, .video: break
            default: continue
            }
            let area = fragment.frame.width * fragment.frame.height
            if let current = best, current.area >= area { continue }
            guard let sub = sublayers[layerIdentity(for: fragment)],
                  let image = Self.firstImage(in: sub) else { continue }
            best = (area, image)
        }
        return best?.image
    }

    /// The layer of the largest image, GIF or video fragment among `fragments`, image or not.
    func zoomHeroLayer(fragments: [Fragment]) -> CALayer? {
        var best: (area: CGFloat, layer: CALayer)?
        for fragment in fragments {
            switch fragment.content {
            case .image, .gif, .video: break
            default: continue
            }
            let area = fragment.frame.width * fragment.frame.height
            if let current = best, current.area >= area { continue }
            guard let sub = sublayers[layerIdentity(for: fragment)] else { continue }
            best = (area, sub)
        }
        return best?.layer
    }

    /// The registered key of the cell's largest video, if it has one.
    func zoomVideoKey() -> BlockKey? {
        videoHosts.values
            .filter { $0.registeredKey != nil }
            .max { $0.size.width * $0.size.height < $1.size.width * $1.size.height }?
            .registeredKey
    }

    /// The registered keys of every video in the cell.
    var zoomVideoKeys: [BlockKey] {
        videoHosts.values.compactMap(\.registeredKey)
    }

    private static func firstImage(in layer: CALayer) -> CGImage? {
        if let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
            return (contents as! CGImage)
        }
        for sub in layer.sublayers ?? [] {
            if let image = firstImage(in: sub) { return image }
        }
        return nil
    }
}
#endif
