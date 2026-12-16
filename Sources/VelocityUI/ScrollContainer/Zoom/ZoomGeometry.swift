// ZoomGeometry.swift

import CoreGraphics

/// Pure rect math for the zoom transition.
enum ZoomGeometry {

    /// The largest rect of width-to-height `aspect` that fits inside `rect`, centered.
    ///
    /// A grid cell shows the center crop of its photo at the cell's aspect, so in the detail the
    /// same pixels sit in this rect inside the photo's frame: flying the cell's image here lands
    /// it on the matching part of the detail photo without stretching or clipping.
    static func inscribed(aspect: CGFloat, in rect: CGRect) -> CGRect {
        guard aspect > 0, rect.width > 0, rect.height > 0 else { return rect }
        if rect.width / rect.height > aspect {
            let width = rect.height * aspect
            return CGRect(x: rect.midX - width / 2, y: rect.minY, width: width, height: rect.height)
        }
        let height = rect.width / aspect
        return CGRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height)
    }

    /// Where to put a view of `viewSize` inside a clipping card of `cardSize` so the card shows
    /// exactly the center crop, at the card's aspect, of `photo` (a rect in the view's own
    /// coordinates). Returns the view's `center` in card coordinates and its uniform scale.
    static func placement(photo: CGRect, cardSize: CGSize, viewSize: CGSize) -> (center: CGPoint, scale: CGFloat) {
        guard cardSize.width > 0, cardSize.height > 0 else {
            return (CGPoint(x: viewSize.width / 2, y: viewSize.height / 2), 1)
        }
        let crop = inscribed(aspect: cardSize.width / cardSize.height, in: photo)
        guard crop.width > 0 else { return (CGPoint(x: viewSize.width / 2, y: viewSize.height / 2), 1) }
        let scale = cardSize.width / crop.width
        return (CGPoint(x: scale * (viewSize.width / 2 - crop.minX), y: scale * (viewSize.height / 2 - crop.minY)), scale)
    }

    /// The centered part of `image` with the given width-to-height `aspect`, so it can be drawn
    /// into a rect of that aspect without stretching or a clipping layer.
    static func centerCrop(_ image: CGImage, toAspect aspect: CGFloat) -> CGImage {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        guard aspect > 0, width > 0, height > 0 else { return image }
        let crop: CGRect
        if width / height > aspect {
            let w = (height * aspect).rounded()
            crop = CGRect(x: ((width - w) / 2).rounded(.down), y: 0, width: w, height: height)
        } else {
            let h = (width / aspect).rounded()
            crop = CGRect(x: 0, y: ((height - h) / 2).rounded(.down), width: width, height: h)
        }
        return image.cropping(to: crop) ?? image
    }
}
