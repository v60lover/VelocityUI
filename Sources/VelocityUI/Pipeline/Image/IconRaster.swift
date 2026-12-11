// IconRaster.swift

#if canImport(UIKit)
import UIKit

/// Draws an icon into a BGRA8888 premultiplied bitmap of `size * scale` pixels, aspect-fit and
/// centered. Pure: the glyph comes from UIKit's own symbol/asset lookup, nothing is cached here.
nonisolated func rasterizeIcon(_ descriptor: IconDescriptor, scale: CGFloat) -> CGImage? {
    let side = Int((descriptor.size * scale).rounded(.up))
    guard side > 0, var image = iconImage(descriptor) else { return nil }
    if let tint = descriptor.tint {
        let color = UIColor(red: tint.red, green: tint.green, blue: tint.blue, alpha: tint.alpha)
        image = image.withRenderingMode(.alwaysTemplate).withTintColor(color, renderingMode: .alwaysOriginal)
    }
    guard let ctx = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    ) else { return nil }

    // UIKit draws top-down in points; flip and scale the bottom-up pixel context to match.
    ctx.translateBy(x: 0, y: CGFloat(side))
    ctx.scaleBy(x: scale, y: -scale)
    let box = descriptor.size
    let fit = min(box / max(image.size.width, 1), box / max(image.size.height, 1))
    let drawSize = CGSize(width: image.size.width * fit, height: image.size.height * fit)
    let rect = CGRect(
        x: (box - drawSize.width) / 2, y: (box - drawSize.height) / 2,
        width: drawSize.width, height: drawSize.height)
    UIGraphicsPushContext(ctx)
    image.draw(in: rect)
    UIGraphicsPopContext()
    return ctx.makeImage()
}

private nonisolated func iconImage(_ descriptor: IconDescriptor) -> UIImage? {
    switch descriptor.source {
    case .system(let name):
        let weight = UIImage.SymbolWeight(rawValue: descriptor.weight.rawValue) ?? .regular
        return UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: descriptor.size, weight: weight))
    case .asset(let name, let bundlePath):
        return UIImage(named: name, in: Bundle(path: bundlePath), with: nil)
    }
}

/// Bounded cache of icon rasters, owned by `RenderEnvironment`. A toggled heart flips between two
/// cached bitmaps, so the common tap draws nothing.
///
/// `@unchecked Sendable`: all state lives in `NSCache`, which is thread-safe.
public final class IconRasterCache: @unchecked Sendable {
    private final class Key: NSObject {
        let descriptor: IconDescriptor
        let scale: CGFloat
        init(_ descriptor: IconDescriptor, _ scale: CGFloat) {
            self.descriptor = descriptor
            self.scale = scale
        }
        override var hash: Int {
            var h = Hasher()
            h.combine(descriptor)
            h.combine(scale)
            return h.finalize()
        }
        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? Key else { return false }
            return other.descriptor == descriptor && other.scale == scale
        }
    }

    private let cache = NSCache<Key, CGImage>()

    /// `byteBudget` caps the decoded pixels held; the default fits a few hundred 24pt @3x icons.
    public init(byteBudget: Int = 4 * 1024 * 1024) {
        cache.totalCostLimit = byteBudget
    }

    /// The cached raster, or a fresh one drawn now and cached. Nil when the glyph doesn't exist.
    public func raster(for descriptor: IconDescriptor, scale: CGFloat) -> CGImage? {
        let key = Key(descriptor, scale)
        if let hit = cache.object(forKey: key) { return hit }
        guard let image = rasterizeIcon(descriptor, scale: scale) else { return nil }
        cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }
}
#endif
