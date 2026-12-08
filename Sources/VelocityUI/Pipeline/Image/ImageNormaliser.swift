// ImageNormaliser.swift

#if canImport(UIKit)
import CoreGraphics
import Foundation
import ImageIO

/// Converts a point dimension to pixels using round-half-away-from-zero. Use instead of
/// bare `Int(pts * scale)` (which truncates) so CacheKey, normaliseAndRound, and thumbnail
/// sizing all agree on the same output size.
public nonisolated func pixelLength(_ points: CGFloat, scale: CGFloat) -> Int {
    Int((points * scale).rounded())
}

/// Where `source` lands inside `slot` (pixels, any origin): `.fill` covers the slot and
/// overflows centred (the context clip crops it); `.fit` sits fully inside, centred.
/// Equal ratios give `slot` itself in both modes.
nonisolated func contentRect(source: CGSize, in slot: CGRect, mode: VContentMode) -> CGRect {
    guard source.width > 0, source.height > 0 else { return slot }
    let sx = slot.width / source.width
    let sy = slot.height / source.height
    let k = mode == .fill ? max(sx, sy) : min(sx, sy)
    let w = source.width * k
    let h = source.height * k
    return CGRect(x: slot.midX - w / 2, y: slot.midY - h / 2, width: w, height: h)
}

/// Longest-side pixel bound for an ImageIO thumbnail so it covers (`.fill`) or fits inside
/// (`.fit`) `slotPixels` at the source's own aspect ratio.
nonisolated func thumbnailMaxPixel(source: CGSize, slotPixels: CGSize, mode: VContentMode) -> Int {
    let r = contentRect(source: source, in: CGRect(origin: .zero, size: slotPixels), mode: mode)
    return max(1, Int(max(r.width, r.height).rounded(.up)))
}

/// Source pixel size as displayed: EXIF orientations 5...8 swap width and height.
nonisolated func orientedSize(_ size: CGSize, props: [CFString: Any]?) -> CGSize {
    let o = (props?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
    return (5...8).contains(o) ? CGSize(width: size.height, height: size.width) : size
}

/// Normalises a decoded image to BGRA8888 premultiplied (Core Animation's preferred
/// format) and optionally clips to a rounded rect, in one CGContext blit. `scale` must
/// come from the @MainActor call site — `UIScreen.main` isn't safe off-main. Returns nil
/// only on CGContext OOM. `contentMode` nil stretches the image over the whole target (only
/// for ratio-agnostic inputs such as BlurHash); `.fill`/`.fit` preserve the image's aspect
/// ratio, and `.fit` leaves the letterbox band transparent. `forceRedraw` skips the fast path,
/// so the result never shares storage with `image` (GIF frames must not retain their source).
public nonisolated func normaliseAndRound(
    _ image: CGImage,
    targetSize: CGSize,
    cornerRadius: CGFloat,
    scale: CGFloat = 1,
    contentMode: VContentMode? = nil,
    forceRedraw: Bool = false
) -> CGImage? {
    let w = pixelLength(targetSize.width, scale: scale)
    let h = pixelLength(targetSize.height, scale: scale)
    guard w > 0, h > 0 else { return nil }

    // Fast path: thumbnail already matches CA's preferred format and the exact target pixel
    // size, and no clip is needed — skip the scratch CGContext + blit entirely.
    if !forceRedraw, cornerRadius == 0, image.width == w, image.height == h, isBGRA8888(image) {
        return image
    }

    let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue |
                      CGBitmapInfo.byteOrder32Little.rawValue   // BGRA8888
    let rect = CGRect(x: 0, y: 0, width: w, height: h)

    // Named sRGB, not CGColorSpaceCreateDeviceRGB() — DeviceRGB is untagged, so Core Animation
    // can't recognise it as matching the display's working space and color-matches this layer's
    // contents on every composite (sustained "Color Copied Images", not just first-paint).
    guard let ctx = CGContext(
        data: nil,
        width: w,
        height: h,
        bitsPerComponent: 8,
        bytesPerRow: 0,          // auto-stride: Core Animation can use directly
        space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: bitmapInfo
    ) else { return nil }

    let drawRect = contentMode.map {
        contentRect(source: CGSize(width: image.width, height: image.height), in: rect, mode: $0)
    } ?? rect
    if cornerRadius > 0 {
        let scaledRadius = cornerRadius * scale
        let clipRect = contentMode == .fit ? drawRect : rect
        let path = CGPath(
            roundedRect: clipRect,
            cornerWidth: scaledRadius,
            cornerHeight: scaledRadius,
            transform: nil
        )
        ctx.addPath(path)
        ctx.clip()
    }
    ctx.draw(image, in: drawRect)
    return ctx.makeImage()
}

/// Returns true when a CGImage is already in CA's preferred BGRA8888 format.
public func isBGRA8888(_ image: CGImage) -> Bool {
    let info = image.bitmapInfo
    let alphaInfo = CGImageAlphaInfo(rawValue: info.rawValue & CGBitmapInfo.alphaInfoMask.rawValue)
    let byteOrder = info.intersection(.byteOrderMask)
    return alphaInfo == .premultipliedFirst && byteOrder == .byteOrder32Little
}
#endif
