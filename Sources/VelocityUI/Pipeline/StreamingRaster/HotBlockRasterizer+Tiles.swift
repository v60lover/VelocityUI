// HotBlockRasterizer+Tiles.swift

#if canImport(UIKit)
import UIKit

/// Where the next pure append starts dirtying, recorded from the current last line.
struct TailMetrics {
    /// One line above the last line's top: greedy wrapping only rewraps the last line, and the
    /// extra line covers ink that overflows its line box.
    var dirtyTop: CGFloat = 0
    /// Last paragraph's top (minus slack). Used instead when an append gives a paragraph with no
    /// strong character its first one, which can flip its base direction and realign every line.
    var paragraphDirtyTop: CGFloat = 0
    /// Ink slack around each line, in points (the last line's height).
    var lineSlack: CGFloat = 0
    var paragraphHasStrongCharacter = false
}

/// One line fragment in block coordinates, ready to draw.
struct PlacedLine {
    let line: NSTextLineFragment
    let origin: CGPoint
    let minY: CGFloat
    let maxY: CGFloat
}

extension HotBlockRasterizer {
    /// Re-renders every tile from the dirty band down; returns `nil` when the tail can't be drawn
    /// incrementally (line lookup failed, a line outgrew the canvas) so the caller resets.
    func appendTiles(delta: String, height: CGFloat, bar: LeadingBar?) -> (tiles: [CGImage], redrawnRows: Int)? {
        var dirtyTop = tail.dirtyTop
        if !tail.paragraphHasStrongCharacter,
           Self.containsStrongCharacter(delta.unicodeScalars.prefix { !Self.isParagraphBreak($0) }) {
            dirtyTop = min(dirtyTop, tail.paragraphDirtyTop)
        }
        let newCount = tileCount(forHeight: height)
        let firstDirty = min(Int((dirtyTop / tilePointHeight).rounded(.down)), tiles.count, newCount)
        guard firstDirty < newCount,
              let lines = collectLines(reaching: CGFloat(firstDirty) * tilePointHeight - tail.lineSlack)
        else { return nil }

        var newTiles = Array(tiles.prefix(firstDirty))
        var redrawnRows = 0
        for k in firstDirty..<newCount {
            guard let tile = renderTile(k, height: height, lines: lines, bar: bar) else { return nil }
            newTiles.append(tile)
            redrawnRows += tile.height
        }
        return (newTiles, redrawnRows)
    }

    /// Every line whose bottom reaches below `top`, found without walking from the document start:
    /// hit-test the layout fragment at `top`, enumerate forward, binary-search each fragment's
    /// lines. A giant single-fragment paragraph yields only its lines near the tail.
    private func collectLines(reaching top: CGFloat) -> [PlacedLine]? {
        let lm = measurer.layoutManager
        guard let start = lm.textLayoutFragment(for: CGPoint(x: 0, y: max(0, top))) else { return nil }
        var lines: [PlacedLine] = []
        var walked = 0
        var fitsCanvas = true
        lm.enumerateTextLayoutFragments(from: start.rangeInElement.location, options: [.ensuresLayout]) { fragment in
            walked += 1
            let frame = fragment.layoutFragmentFrame
            // `rasterizeText` would widen the canvas for this fragment; tiles can't follow.
            if (frame.maxX * scale).rounded(.up) > CGFloat(canvasPixelWidth) {
                fitsCanvas = false
                return false
            }
            let fragmentLines = fragment.textLineFragments
            var index = Self.firstLine(in: fragmentLines, originY: frame.minY, below: top)
            while index < fragmentLines.count {
                let line = fragmentLines[index]
                let bounds = line.typographicBounds
                lines.append(PlacedLine(
                    line: line,
                    origin: CGPoint(x: frame.minX + bounds.minX, y: frame.minY + bounds.minY),
                    minY: frame.minY + bounds.minY,
                    maxY: frame.minY + bounds.maxY
                ))
                index += 1
            }
            return true
        }
        _testHooks.lastWalkedFragmentCount = walked
        return fitsCanvas ? lines : nil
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
    private func renderTile(_ k: Int, height: CGFloat, lines: [PlacedLine], bar: LeadingBar?) -> CGImage? {
        let bandTop = CGFloat(k) * tilePointHeight
        let bandHeight = bandHeight(ofTile: k, height: height)
        let bandBottom = bandTop + bandHeight
        let slack = tail.lineSlack
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: CGFloat(canvasPixelWidth) / scale, height: bandHeight), format: format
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
        _testHooks.lastRedrawnFragmentCount += drawn
        return image.cgImage.flatMap(trimmedToCanvas)
    }

    // MARK: - Tail metrics

    func recordTailMetrics(appendedDelta delta: String) {
        let scalars = delta.unicodeScalars
        if let lastBreak = scalars.lastIndex(where: Self.isParagraphBreak) {
            tail.paragraphHasStrongCharacter = Self.containsStrongCharacter(scalars[scalars.index(after: lastBreak)...])
        } else if Self.containsStrongCharacter(scalars) {
            tail.paragraphHasStrongCharacter = true
        }
        recordTailGeometry()
    }

    func recordTailMetrics(resetContent content: String) {
        let lastParagraph = content.unicodeScalars.reversed().prefix { !Self.isParagraphBreak($0) }
        tail.paragraphHasStrongCharacter = Self.containsStrongCharacter(lastParagraph)
        recordTailGeometry()
    }

    /// Reads only the last layout fragment (reverse enumeration), never the whole document.
    private func recordTailGeometry() {
        let lm = measurer.layoutManager
        var lastFragment: NSTextLayoutFragment?
        lm.enumerateTextLayoutFragments(from: lm.documentRange.endLocation, options: [.reverse, .ensuresLayout]) { fragment in
            lastFragment = fragment
            return false
        }
        guard let fragment = lastFragment, let lastLine = fragment.textLineFragments.last else {
            // Unknown tail: the next append redraws every tile, which is still correct.
            tail.dirtyTop = 0
            tail.paragraphDirtyTop = 0
            return
        }
        let frame = fragment.layoutFragmentFrame
        let lineHeight = lastLine.typographicBounds.height
        tail.lineSlack = lineHeight
        tail.dirtyTop = max(0, frame.minY + lastLine.typographicBounds.minY - lineHeight)
        tail.paragraphDirtyTop = max(0, frame.minY - lineHeight)
    }

    private static func isParagraphBreak(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "\n" || scalar == "\r" || scalar == "\u{2029}"
    }

    /// Letters approximate bidi-strong (L/R/AL) characters; the rare non-letter strong character
    /// is not detected.
    private static func containsStrongCharacter<S: Sequence>(_ scalars: S) -> Bool where S.Element == Unicode.Scalar {
        scalars.contains { $0.properties.isAlphabetic }
    }
}
#endif
