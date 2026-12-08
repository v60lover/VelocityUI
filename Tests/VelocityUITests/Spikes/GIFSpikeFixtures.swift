// GIFSpikeFixtures.swift

#if canImport(UIKit)
import CoreGraphics
import Foundation
import ImageIO

/// One GIF frame: a sub-rect of the canvas filled with palette indices.
struct SpikeGIFFrame {
    var x = 0, y = 0, width: Int, height: Int
    var indices: [UInt8]
    var delayCentiseconds: UInt16 = 10
    /// GIF disposal method: 1 keep, 2 restore to background, 3 restore previous.
    var disposal: UInt8 = 1
    var transparentIndex: UInt8?
}

/// Minimal GIF89a writer. ImageIO's encoder cannot emit partial frames, disposal methods
/// or exact delays, so fixtures are built by hand (LZW with a clear code every 250 codes,
/// i.e. valid but uncompressed).
enum SpikeGIF {
    /// Index 1 red, 2 blue, 3 green; 4... a gradient so frames are never blank.
    static var palette: [UInt8] {
        var p = [UInt8](repeating: 0, count: 768)
        func set(_ i: Int, _ r: UInt8, _ g: UInt8, _ b: UInt8) { p[i * 3] = r; p[i * 3 + 1] = g; p[i * 3 + 2] = b }
        set(1, 255, 0, 0); set(2, 0, 0, 255); set(3, 0, 255, 0)
        for i in 4..<256 { set(i, UInt8(i), UInt8(255 - i), UInt8((i * 7) & 255)) }
        return p
    }

    static func build(width: Int, height: Int, frames: [SpikeGIFFrame], loopCount: UInt16 = 0) -> Data {
        var d = Data("GIF89a".utf8)
        d += le(width)
        d += le(height)
        d += [0xF7, 0, 0]
        d += palette
        d += [0x21, 0xFF, 0x0B]
        d += Data("NETSCAPE2.0".utf8)
        d += [0x03, 0x01]
        d += le(Int(loopCount))
        d.append(0x00)
        for f in frames {
            let packed = (f.disposal << 2) | (f.transparentIndex == nil ? 0 : 1)
            d += [0x21, 0xF9, 0x04, packed]
            d += le(Int(f.delayCentiseconds))
            d += [f.transparentIndex ?? 0, 0x00, 0x2C]
            d += le(f.x); d += le(f.y); d += le(f.width); d += le(f.height)
            d += [0x00, 0x08]
            d += subBlocks(lzw(f.indices))
        }
        d.append(0x3B)
        return d
    }

    /// Full-canvas frame whose pattern changes with `index`.
    static func patternFrame(size: Int, index: Int, delay: UInt16 = 10) -> SpikeGIFFrame {
        var px = [UInt8](repeating: 0, count: size * size)
        for y in 0..<size { for x in 0..<size { px[y * size + x] = UInt8(4 + (x + y + 3 * index) % 250) } }
        return SpikeGIFFrame(width: size, height: size, indices: px, delayCentiseconds: delay)
    }

    /// Small sub-rect frame (keep disposal), so composing frame N needs frames before it.
    static func patchFrame(canvas: Int, index: Int, patch: Int) -> SpikeGIFFrame {
        let x = (index * 37) % (canvas - patch), y = (index * 53) % (canvas - patch)
        let px = [UInt8](repeating: UInt8(4 + (index * 11) % 250), count: patch * patch)
        return SpikeGIFFrame(x: x, y: y, width: patch, height: patch, indices: px)
    }

    private static func le(_ v: Int) -> [UInt8] { [UInt8(v & 255), UInt8((v >> 8) & 255)] }

    private static func lzw(_ indices: [UInt8]) -> [UInt8] {
        var out = [UInt8](), acc = 0, bits = 0
        func emit(_ code: Int) {
            acc |= code << bits; bits += 9
            while bits >= 8 { out.append(UInt8(acc & 255)); acc >>= 8; bits -= 8 }
        }
        var n = 0
        for v in indices {
            if n % 250 == 0 { emit(256) }
            emit(Int(v)); n += 1
        }
        emit(257)
        if bits > 0 { out.append(UInt8(acc & 255)) }
        return out
    }

    private static func subBlocks(_ bytes: [UInt8]) -> [UInt8] {
        var out = [UInt8](), i = 0
        while i < bytes.count {
            let n = min(255, bytes.count - i)
            out.append(UInt8(n)); out += bytes[i..<(i + n)]; i += n
        }
        out.append(0)
        return out
    }
}

/// RGBA readback so tests can check pixels regardless of the image's own format.
struct SpikePixels {
    let width: Int, height: Int
    private let bytes: [UInt8]

    init?(_ image: CGImage) {
        let width = image.width, height = image.height
        var buf = [UInt8](repeating: 0, count: width * height * 4)
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }
        self.width = width; self.height = height; bytes = buf
    }

    /// (r, g, b, a), origin top-left.
    func at(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
        let o = (y * width + x) * 4
        return (Int(bytes[o]), Int(bytes[o + 1]), Int(bytes[o + 2]), Int(bytes[o + 3]))
    }

    var isBlank: Bool { Set(stride(from: 0, to: bytes.count, by: 4).map { Int(bytes[$0]) << 8 | Int(bytes[$0 + 1]) }).count <= 1 }
}
#endif
