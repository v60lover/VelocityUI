// TextureImageRounding.swift

import UIKit

/// Decode-time rounding for Texture's `imageModificationBlock`, shared by the light and post cells.
enum TextureImageRounding {
    /// Crops `image` to the node's shape (aspect fill, centred) and rounds that visible part.
    /// `shown` is the node's size in points; the radius is scaled into image points, and the
    /// output keeps the image's own scale so no extra pixels are drawn.
    static func roundedCrop(_ image: UIImage, to shown: CGSize, cornerRadius: CGFloat) -> UIImage {
        guard shown.width > 0, shown.height > 0 else { return image }
        let fill = min(image.size.width / shown.width, image.size.height / shown.height)
        let crop = CGSize(width: shown.width * fill, height: shown.height * fill)
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: crop, format: format).image { _ in
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: crop), cornerRadius: cornerRadius * fill).addClip()
            image.draw(at: CGPoint(x: (crop.width - image.size.width) / 2, y: (crop.height - image.size.height) / 2))
        }
    }
}
