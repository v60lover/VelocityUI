// TextTileRenderer.swift

#if canImport(UIKit)
import UIKit

/// One line fragment in block coordinates, ready to draw.
struct PlacedLine {
    let line: NSTextLineFragment
    let origin: CGPoint
    let minY: CGFloat
    let maxY: CGFloat
}

/// Draws single tiles of a text block straight from a laid-out `NSTextLayoutManager`. Shared by
/// `HotBlockRasterizer` (append) and `rasterizeTextTiles` (cold/repair), so a tile is the same
/// pixels whichever path drew it.
enum TextTileRenderer {
    /// Every line whose bottom reaches below `top` (and whose top is above `bottom`, when given),
    /// found without walking from the document start: hit-test the layout fragment at `top`,
    /// enumerate forward, binary-search each fragment's lines. A giant single-fragment paragraph
    /// yields only the lines near the requested band. `nil` when the lookup fails or a fragment
    /// would widen the canvas.
    static func collectLines(
        in lm: NSTextLayoutManager, reaching top: CGFloat, until bottom: CGFloat? = nil,
        scale: CGFloat, canvasPixelWidth: Int
    ) -> (lines: [PlacedLine], walkedFragments: Int)? {
        guard let start = lm.textLayoutFragment(for: CGPoint(x: 0, y: max(0, top))) else { return nil }
        var lines: [PlacedLine] = []
        var walked = 0
        var fitsCanvas = true
        lm.enumerateTextLayoutFragments(from: start.rangeInElement.location, options: [.ensuresLayout]) { fragment in
            walked += 1
            let frame = fragment.layoutFragmentFrame
            if let bottom, frame.minY > bottom { return false }
            // `rasterizeText` would widen the canvas for this fragment; tiles can't follow.
            if (frame.maxX * scale).rounded(.up) > CGFloat(canvasPixelWidth) {
                fitsCanvas = false
                return false
            }
            let fragmentLines = fragment.textLineFragments
            var index = firstLine(in: fragmentLines, originY: frame.minY, below: top)
            while index < fragmentLines.count {
                let bounds = fragmentLines[index].typographicBounds
                if let bottom, frame.minY + bounds.minY > bottom { break }
                lines.append(PlacedLine(
                    line: fragmentLines[index],
                    origin: CGPoint(x: frame.minX + bounds.minX, y: frame.minY + bounds.minY),
                    minY: frame.minY + bounds.minY,
                    maxY: frame.minY + bounds.maxY
                ))
                index += 1
            }
            return true
        }
        return fitsCanvas ? (lines, walked) : nil
    }

    private static func firstLine(in lines: [NSTextLineFragment], originY: CGFloat, below top: CGFloat) -> Int {
        var low = 0
        var high = lines.count
        while low < high {
            let mid = (low + high) / 2
            if originY + lines[mid].typographicBounds.maxY > top { high = mid } else { low = mid + 1 }
        }
        return low
    }

    /// Draws tile `k` whole with the same renderer format and draw ops as `rasterizeText`, shifted
    /// by the tile's whole-pixel top, so its pixels equal the matching rows of a fresh render.
    /// Exception: a bitmap glyph (emoji) cut by a canvas edge resamples ±1 per channel.
    static func renderTile(
        _ k: Int, grid: TextTileGrid, lines: [PlacedLine], slack: CGFloat, bar: LeadingBar?, canvasPixelWidth: Int
    ) -> (image: CGImage, drawnLines: Int)? {
        let bandTop = CGFloat(k) * grid.pointHeight
        let bandHeight = grid.bandHeight(ofTile: k)
        let bandBottom = bandTop + bandHeight
        let format = UIGraphicsImageRendererFormat()
        format.scale = grid.scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: CGFloat(canvasPixelWidth) / grid.scale, height: bandHeight), format: format
        )
        var drawn = 0
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            cg.translateBy(x: 0, y: -bandTop)
            if let bar {
                cg.setFillColor(red: bar.color.red, green: bar.color.green, blue: bar.color.blue, alpha: bar.color.alpha)
                cg.fill(CGRect(x: 0, y: bandTop, width: bar.width, height: bandHeight))
            }
            // An extra line is harmless: it only inks pixels a fresh render inks too.
            for placed in lines where placed.maxY + slack > bandTop && placed.minY - slack < bandBottom {
                placed.line.draw(at: placed.origin, in: cg)
                drawn += 1
            }
        }
        guard let cgImage = image.cgImage, let trimmed = trimmed(cgImage, toWidth: canvasPixelWidth) else { return nil }
        return (trimmed, drawn)
    }

    /// A renderer can round a width of `canvasPixelWidth / scale` points up by one pixel; crop it
    /// back so every tile has exactly the canvas width.
    static func trimmed(_ image: CGImage, toWidth width: Int) -> CGImage? {
        if image.width == width { return image }
        guard image.width > width else { return nil }
        return image.cropping(to: CGRect(x: 0, y: 0, width: width, height: image.height))
    }
}
#endif
