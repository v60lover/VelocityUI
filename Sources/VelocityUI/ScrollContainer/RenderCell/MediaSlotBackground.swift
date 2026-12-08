// MediaSlotBackground.swift

#if canImport(UIKit)
import UIKit

/// The gray slot behind a video or GIF until pixels arrive. Rounded slots use a pre-rounded
/// nine-slice image (no `cornerRadius` on layers); square slots a plain fill.
enum MediaSlotBackground {
    static func apply(to layer: CALayer, radius: CGFloat) {
        if radius > 0 {
            let gray = VColorDescriptor(red: 0.9, green: 0.9, blue: 0.92, alpha: 1)
            layer.backgroundColor = nil
            layer.contents = rasterizeCodeBlockBackground(cornerRadius: radius, color: gray)
            layer.contentsCenter = codeBlockBackgroundContentsCenter(cornerRadius: radius)
        } else {
            layer.contents = nil
            layer.backgroundColor = UIColor.systemGray5.cgColor
        }
    }
}
#endif
