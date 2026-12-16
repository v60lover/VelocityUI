// RenderCell+ImageCrop.swift

#if canImport(UIKit)
import UIKit

extension RenderCell {

    /// The part of an image a slot shows: its centred crop at the slot's aspect, in unit
    /// coordinates. A `.fill` image may arrive at its own aspect, larger than its slot (the whole
    /// preview, so a zoom can open on it); every other image already matches its slot and gets the
    /// unit rect. Within 1% the aspects count as equal, so pixel rounding never crops.
    nonisolated static func centerCrop(image: CGSize, slot: CGSize) -> CGRect {
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard image.width > 0, image.height > 0, slot.width > 0, slot.height > 0 else { return unit }
        let imageAspect = image.width / image.height
        let slotAspect = slot.width / slot.height
        guard abs(imageAspect - slotAspect) > slotAspect * 0.01 else { return unit }
        if imageAspect > slotAspect {
            let w = slotAspect / imageAspect
            return CGRect(x: (1 - w) / 2, y: 0, width: w, height: 1)
        }
        let h = imageAspect / slotAspect
        return CGRect(x: 0, y: (1 - h) / 2, width: 1, height: h)
    }

    /// Points `layer` at the slot's part of its current image contents; resets to the whole
    /// contents when it holds no image. Arithmetic only, safe on the scroll path.
    func syncImageCrop(_ layer: CALayer) {
        var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
        if let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
            let image = contents as! CGImage
            crop = Self.centerCrop(image: CGSize(width: image.width, height: image.height), slot: layer.bounds.size)
        }
        if layer.contentsRect != crop { layer.contentsRect = crop }
    }

    /// Non-image fragments always show their whole contents; a reused layer may carry a crop.
    func resetImageCrop(_ layer: CALayer) {
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        if layer.contentsRect != unit { layer.contentsRect = unit }
    }
}
#endif
