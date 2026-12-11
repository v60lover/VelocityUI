// RenderCell+Icon.swift

#if canImport(UIKit)
import UIKit

extension RenderCell {

    /// Draws `descriptor` into `layer` unless it already shows it. Synchronous: a toggled icon
    /// is a cache hit, a cold one is a tiny CGContext draw.
    func paintIcon(_ descriptor: IconDescriptor, identity: LayerIdentity, into layer: CALayer) {
        layer.backgroundColor = nil
        guard iconByIdentity[identity] != descriptor || layer.contents == nil else { return }
        layer.contents = iconRasters?.raster(for: descriptor, scale: displayScale)
            ?? rasterizeIcon(descriptor, scale: displayScale)
        iconByIdentity[identity] = descriptor
    }

    /// Repaints only the icon layers among `fragments`, leaving every other layer as it is.
    /// Lets an appearance-only toggle show the new glyph before the pipeline re-commits the cell.
    func refreshIcons(_ fragments: [Fragment]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for fragment in fragments {
            guard case .icon(let descriptor) = fragment.content else { continue }
            let identity = layerIdentity(for: fragment)
            guard let layer = sublayers[identity] else { continue }
            paintIcon(descriptor, identity: identity, into: layer)
        }
        CATransaction.commit()
    }
}
#endif
