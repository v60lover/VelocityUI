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

    private func collectLines(reaching top: CGFloat) -> [PlacedLine]? {
        guard let found = TextTileRenderer.collectLines(
            in: measurer.layoutManager, reaching: top, scale: scale, canvasPixelWidth: canvasPixelWidth
        ) else { return nil }
        _testHooks.lastWalkedFragmentCount = found.walkedFragments
        return found.lines
    }

    private func renderTile(_ k: Int, height: CGFloat, lines: [PlacedLine], bar: LeadingBar?) -> CGImage? {
        let grid = TextTileGrid(pointHeight: tilePointHeight, scale: scale, blockHeight: height)
        guard let tile = TextTileRenderer.renderTile(
            k, grid: grid, lines: lines, slack: tail.lineSlack, bar: bar, canvasPixelWidth: canvasPixelWidth
        ) else { return nil }
        _testHooks.lastRedrawnFragmentCount += tile.drawnLines
        return tile.image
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
