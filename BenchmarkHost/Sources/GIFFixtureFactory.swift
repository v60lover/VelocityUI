// GIFFixtureFactory.swift

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Builds the GIF benchmark's animations on device with ImageIO, so runs need no network and
/// every launch scrolls the same bytes. Files are cached under Caches/ and reused.
enum GIFFixtureFactory {
    static let count = 40
    static let side = 240
    static let frames = 24
    /// 25 fps, a common GIF rate; the driver ticks at 2x the fastest GIF, capped at 120.
    static let frameDelay = 0.04
    private static let version = "v1"

    /// Returns `count` file URLs, generating only the missing ones. Call off the main actor.
    static func urls() throws -> [URL] {
        let caches = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = caches.appendingPathComponent("gif-bench-\(version)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return try (0..<count).map { n in
            let url = dir.appendingPathComponent("gif-\(n).gif")
            if !FileManager.default.fileExists(atPath: url.path) { try write(variant: n, to: url) }
            return url
        }
    }

    private static func write(variant n: Int, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let fileProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary
        CGImageDestinationSetProperties(dest, fileProps)
        let frameProps = [kCGImagePropertyGIFDictionary: [
            kCGImagePropertyGIFDelayTime: frameDelay, kCGImagePropertyGIFUnclampedDelayTime: frameDelay,
        ]] as CFDictionary
        for f in 0..<frames {
            guard let image = frame(variant: n, index: f) else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(dest, image, frameProps)
        }
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// A hue-shifted background with a ball orbiting the center: every frame differs everywhere
    /// the ball passes, like real GIF content.
    private static func frame(variant n: Int, index f: Int) -> CGImage? {
        let s = side
        guard let ctx = CGContext(
            data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let hue = CGFloat(n) / CGFloat(count)
        let t = CGFloat(f) / CGFloat(frames)
        ctx.setFillColor(color(hue: hue, brightness: 0.85))
        ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
        ctx.setFillColor(color(hue: (hue + 0.5).truncatingRemainder(dividingBy: 1), brightness: 0.6))
        let stripe = CGFloat(s) / 6
        for i in 0..<6 where i % 2 == 0 {
            ctx.fill(CGRect(x: CGFloat(i) * stripe + t * stripe * 2, y: 0, width: stripe, height: CGFloat(s)))
        }
        let angle = t * 2 * .pi
        let r = CGFloat(s) * 0.3
        let center = CGPoint(x: CGFloat(s) / 2 + cos(angle) * r, y: CGFloat(s) / 2 + sin(angle) * r)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: center.x - 24, y: center.y - 24, width: 48, height: 48))
        return ctx.makeImage()
    }

    private static func color(hue: CGFloat, brightness: CGFloat) -> CGColor {
        // HSV -> RGB with full saturation.
        let h = hue * 6, i = Int(h) % 6, fpart = h - CGFloat(Int(h))
        let v = brightness, p: CGFloat = 0, q = v * (1 - fpart), t = v * fpart
        let (r, g, b): (CGFloat, CGFloat, CGFloat) = [(v, t, p), (q, v, p), (p, v, t), (p, q, v), (t, p, v), (v, p, q)][i]
        return CGColor(red: r, green: g, blue: b, alpha: 1)
    }
}
