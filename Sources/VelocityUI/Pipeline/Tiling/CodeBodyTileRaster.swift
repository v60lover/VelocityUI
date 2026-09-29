// CodeBodyTileRaster.swift

#if canImport(UIKit)
import UIKit

/// Draws only tiles `tileIndices` of a tall code body, each pixel-equal to the same rows of a
/// whole-body raster. Tokenizes the body once for all demanded tiles, then draws just their lines.
nonisolated func rasterizeCodeBodyTiles(
    _ descriptor: TextDescriptor,
    language: String?,
    frameHeight: CGFloat,
    scale: CGFloat,
    grid: TextTileGrid,
    tileIndices: [Int],
    highlightRegistry: HighlightRegistry,
    theme: Theme
) -> TextTileRaster? {
    guard !tileIndices.isEmpty, frameHeight > 0 else { return nil }
    let lines = descriptor.content.components(separatedBy: "\n")[...]
    let grammar = highlightRegistry.grammar(for: LanguageID(fenceInfo: language))
    let colorRuns = TreeSitterHighlighter().colorRuns(for: lines, grammar: grammar, theme: theme)
    let code = makeCodeTextDescriptor(lines: lines, colorRuns: colorRuns, font: descriptor.font, theme: theme)
    return rasterizeTextTiles(
        code, layoutWidth: .greatestFiniteMagnitude,
        outputSize: CGSize(width: 1, height: frameHeight), scale: scale,
        grid: grid, tileIndices: tileIndices, inkGuard: codeInkRightGuard
    )
}

/// Tile artifacts of one tall code body for `indices`, stamped with the theme/scale identity.
/// Empty when nothing is demanded or the draw fails; the reader then reports the tiles missing.
nonisolated func rasterizeTiledCodeBodyArtifacts(
    _ descriptor: TextDescriptor, language: String?, fragment: Fragment, key: BlockKey,
    grid: TextTileGrid, indices: [Int], scale: CGFloat,
    highlightRegistry: HighlightRegistry, themeSnapshot: HighlightThemeSnapshot
) -> [TextBitmapArtifact] {
    guard let raster = rasterizeCodeBodyTiles(
        descriptor, language: language, frameHeight: fragment.frame.height, scale: scale,
        grid: grid, tileIndices: indices, highlightRegistry: highlightRegistry, theme: themeSnapshot.theme
    ) else { return [] }
    let identity = CodeBodyRasterIdentity(themeGeneration: themeSnapshot.generation, scale: scale)
    return raster.tiles.map { tile in
        TextBitmapArtifact(
            fragmentID: fragment.id, key: key, image: tile.image,
            size: textBitmapPointSize(tile.image, scale: scale), codeBodyIdentity: identity,
            tile: TextTileSlice(index: tile.index, blockSize: raster.canvasSize)
        )
    }
}
#endif
