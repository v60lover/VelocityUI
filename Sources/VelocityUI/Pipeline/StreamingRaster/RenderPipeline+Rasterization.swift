// RenderPipeline+Rasterization.swift

import CoreGraphics

/// One rasterized text/table/math bitmap, keyed for `FrozenBitmapStore`. Declared outside the
/// `canImport(UIKit)` gate below (needs only CoreGraphics) so non-UIKit builds can still store it
/// on `CellEntry` (see `WorkingRange.swift`) — the functions that produce it stay UIKit-only.
struct TextBitmapArtifact: @unchecked Sendable {
    /// The `NodeTable` node index (or synthetic chrome id) this bitmap was rasterized for —
    /// stable across items sharing the same `LayoutCache` entry, since it's the same node
    /// structure. Lets a `LayoutCache` hit re-key a cached artifact to the requesting item's own
    /// `BlockKey` (`itemID`/`blockID` differ per item) without re-rasterizing the pixels.
    let fragmentID: Int
    let key: BlockKey
    let image: CGImage
    let size: CGSize
    /// `CGImage` is immutable; this optional identity is present only for code-body rasters.
    let codeBodyIdentity: CodeBodyRasterIdentity?
    /// Set when `image` is one tile of a tall paragraph, not the whole block.
    let tile: TextTileSlice?

    init(
        fragmentID: Int, key: BlockKey, image: CGImage, size: CGSize,
        codeBodyIdentity: CodeBodyRasterIdentity?, tile: TextTileSlice? = nil
    ) {
        self.fragmentID = fragmentID
        self.key = key
        self.image = image
        self.size = size
        self.codeBodyIdentity = codeBodyIdentity
        self.tile = tile
    }

    /// Where `FrozenBitmapStore` keeps this bitmap: the block key, or its tile key.
    var storageKey: BlockKey { tile.map { key.tile($0.index) } ?? key }

    func rekeyed(to newKey: BlockKey) -> TextBitmapArtifact {
        TextBitmapArtifact(
            fragmentID: fragmentID, key: newKey, image: image, size: size,
            codeBodyIdentity: codeBodyIdentity, tile: tile
        )
    }
}

/// A tile artifact's position, plus the whole-block canvas its fragment frame should match.
struct TextTileSlice: Sendable {
    let index: Int
    let blockSize: CGSize
}

#if canImport(UIKit)
import Foundation
import SwaTex
import SwaTexRender

/// Width a text node wraps at inside a column: its `maxWidthFraction` of the column, minus bubble
/// padding. Raster and selection both call this so their line breaks cannot disagree.
nonisolated func textWrapWidth(_ descriptor: TextDescriptor, columnWidth: CGFloat) -> CGFloat {
    let padding = descriptor.backgroundChrome?.padding ?? .zero
    return max(0, columnWidth * CGFloat(descriptor.maxWidthFraction) - padding.leading - padding.trailing)
}

/// Rasterizes plain text normally and code bodies with syntax highlighting and no wrapping.
/// A supplied body raster has already passed layout and raster-identity checks, so reuse skips
/// tree-sitter tokenization and wide rasterization.
nonisolated func rasterizeTextFragment(
    _ descriptor: TextDescriptor,
    frameSize: CGSize,
    layoutWidth: CGFloat,
    scale: CGFloat,
    highlightRegistry: HighlightRegistry,
    theme: Theme,
    existingBodyRaster: (image: CGImage, size: CGSize)?,
    formulaCache: FormulaCache? = nil,
    fontProvider: KaTeXFontProvider? = nil
) -> (image: CGImage?, size: CGSize, retokenized: Bool) {
    guard case .body(let chrome) = descriptor.codeBlockRole else {
        let wrapWidth = textWrapWidth(descriptor, columnWidth: layoutWidth)
        let image = rasterizeText(
            descriptor, layoutWidth: wrapWidth, outputSize: frameSize, scale: scale,
            formulaCache: formulaCache, fontProvider: fontProvider
        )
        return (image, image.map { textBitmapPointSize($0, scale: scale) } ?? frameSize, false)
    }
    if let existingBodyRaster {
        return (existingBodyRaster.image, existingBodyRaster.size, false)
    }
    let lines = descriptor.content.components(separatedBy: "\n")[...]
    let grammar = highlightRegistry.grammar(for: LanguageID(fenceInfo: chrome.language))
    let colorRuns = TreeSitterHighlighter().colorRuns(for: lines, grammar: grammar, theme: theme)
    let (image, size) = rasterizeCodeBlockSync(
        lines: lines, colorRuns: colorRuns, font: descriptor.font, theme: theme, scale: scale
    ) { d, w in TextMeasurementContext().measure(d, width: w) }
    return (image, size, true)
}

/// A layout-cache hit guarantees unchanged content. Reuse additionally requires an exact match
/// for the theme generation and display scale that produced the cached pixels.
///
/// Returns the regenerated-code-body count alongside the artifacts, which the caller reports
/// through `RenderEnvironment.codeBodyRetokenizeObserver` — production-safe observability for the
/// cache-hit reuse invariant, mirroring `pipelineTaskSpawnObserver`.
nonisolated func rasterizeTextArtifacts(
    table: NodeTable,
    fragments: [Fragment],
    layoutWidth: CGFloat,
    scale: CGFloat,
    highlightRegistry: HighlightRegistry,
    themeSnapshot: HighlightThemeSnapshot,
    reusableFrom: FrozenBitmapStore?,
    formulaCache: FormulaCache? = nil,
    fontProvider: KaTeXFontProvider? = nil,
    tileDemand: TextTileDemand = .leading
) -> (artifacts: [TextBitmapArtifact], codeBodyRetokenizeCount: Int) {
    let itemID = table.itemID
    let ordinals = table.leafOrdinals()
    let codeBodyIdentity = CodeBodyRasterIdentity(
        themeGeneration: themeSnapshot.generation,
        scale: scale
    )
    var retokenizeCount = 0
    let artifacts: [TextBitmapArtifact] = fragments.flatMap { fragment -> [TextBitmapArtifact] in
        guard case .text(let descriptor) = fragment.content else { return [] }
        let key = canonicalBlockKey(boxedItemID: itemID, fragment: fragment, logicalOrdinal: ordinals[fragment.id] ?? fragment.id)
        let isCodeBody: Bool
        if case .body = descriptor.codeBlockRole { isCodeBody = true } else { isCodeBody = false }
        // A tall paragraph is drawn tile by tile, only the demanded tiles not already stored.
        if !isCodeBody, let grid = TextTileGrid(blockHeight: fragment.frame.height, scale: scale), descriptor.ruleColor == nil {
            return rasterizeTiledTextArtifacts(
                descriptor, fragment: fragment, key: key, grid: grid, layoutWidth: layoutWidth, scale: scale,
                indices: tileDemand.indices(forFragment: fragment.id, grid: grid).filter { reusableFrom?.bitmap(for: key.tile($0)) == nil },
                formulaCache: formulaCache, fontProvider: fontProvider
            )
        }
        // A tall code body is drawn as tiles too: only demanded tiles, one tokenize per call.
        if case .body(let chrome) = descriptor.codeBlockRole,
           let grid = TextTileGrid(blockHeight: fragment.frame.height, scale: scale) {
            let indices = tileDemand.indices(forFragment: fragment.id, grid: grid).filter {
                reusableFrom?.codeBodyRaster(for: key.tile($0), identity: codeBodyIdentity) == nil
            }
            let tiles = rasterizeTiledCodeBodyArtifacts(
                descriptor, language: chrome.language, fragment: fragment, key: key, grid: grid, indices: indices,
                scale: scale, highlightRegistry: highlightRegistry, themeSnapshot: themeSnapshot
            )
            if !tiles.isEmpty { retokenizeCount += 1 }
            return tiles
        }
        let existing: (image: CGImage, size: CGSize)? = isCodeBody
            ? reusableFrom?.codeBodyRaster(for: key, identity: codeBodyIdentity)
            : nil
        let (image, size, retokenized) = rasterizeTextFragment(
            descriptor, frameSize: fragment.frame.size, layoutWidth: layoutWidth, scale: scale,
            highlightRegistry: highlightRegistry,
            theme: themeSnapshot.theme,
            existingBodyRaster: existing,
            formulaCache: formulaCache, fontProvider: fontProvider
        )
        guard let image else { return [] }
        if retokenized { retokenizeCount += 1 }
        return [TextBitmapArtifact(
            fragmentID: fragment.id, key: key, image: image, size: size,
            codeBodyIdentity: isCodeBody ? codeBodyIdentity : nil
        )]
    }
    return (artifacts, retokenizeCount)
}

/// Tile artifacts of one tall paragraph for `indices`. Empty when nothing is demanded or the
/// tile draw fails; the reader then reports the tiles missing and repair retries.
private nonisolated func rasterizeTiledTextArtifacts(
    _ descriptor: TextDescriptor, fragment: Fragment, key: BlockKey, grid: TextTileGrid,
    layoutWidth: CGFloat, scale: CGFloat, indices: [Int],
    formulaCache: FormulaCache?, fontProvider: KaTeXFontProvider?
) -> [TextBitmapArtifact] {
    guard !indices.isEmpty,
          let raster = rasterizeTextTiles(
              descriptor, layoutWidth: textWrapWidth(descriptor, columnWidth: layoutWidth),
              outputSize: fragment.frame.size, scale: scale, grid: grid, tileIndices: indices,
              formulaCache: formulaCache, fontProvider: fontProvider
          )
    else { return [] }
    return raster.tiles.map { tile in
        TextBitmapArtifact(
            fragmentID: fragment.id, key: key, image: tile.image,
            size: textBitmapPointSize(tile.image, scale: scale), codeBodyIdentity: nil,
            tile: TextTileSlice(index: tile.index, blockSize: raster.canvasSize)
        )
    }
}

/// Rasterizes every `.table` fragment into one BGRA8888 premultiplied `CGImage`, mirroring
/// `rasterizeTextArtifacts`'s shape. Re-solves column widths and cell layout from the original
/// `MarkdownTableDescriptor` (looked up back on `table.nodes[fragment.id]`, same as
/// `materializeCodeBlockFragments`'s callers re-derive code text from `CodeBlockDescriptor`) --
/// `extractFragments` only carries geometry forward, not the cell grid itself.
///
/// Always a full re-raster, never an incremental append -- a table's column widths are a
/// function of every row, so a newly-arrived row can retroactively resize columns under
/// already-rasterized rows. TABLE_RENDER_DESIGN.md "Streaming" describes exactly this: a hot
/// table re-rasterizes whole, unlike a hot code body's independent per-line tiles.
nonisolated func rasterizeTableArtifacts(
    table: NodeTable,
    fragments: [Fragment],
    scale: CGFloat,
    formulaCache: FormulaCache? = nil,
    fontProvider: KaTeXFontProvider? = nil
) -> [TextBitmapArtifact] {
    let itemID = table.itemID
    let ordinals = table.leafOrdinals()
    return fragments.compactMap { fragment -> TextBitmapArtifact? in
        guard case .table = fragment.content,
              fragment.id >= 0, fragment.id < table.nodes.count,
              case .table(let descriptor) = table.nodes[fragment.id]
        else { return nil }
        let key = canonicalBlockKey(boxedItemID: itemID, fragment: fragment, logicalOrdinal: ordinals[fragment.id] ?? fragment.id)
        // Cells tokenize inline runs the same way paragraphs do (gojy.2), so a cell's `$...$`
        // gets the same cached typeset path as a paragraph's -- matches LayoutEngine's `.table`
        // measure case, which already threads `formulaCache` into this same `ctx.measure` call.
        let measure: TextMeasure = { d, w in TextMeasurementContext().measure(d, width: w, formulaCache: formulaCache) }
        // solve/layout/raster must share one padding value (rasterizeTable's precondition).
        let padding = TableCellPadding.default
        let solution = solveColumnWidths(
            cells: descriptor.cells, availableWidth: fragment.frame.width, measure: measure, padding: padding
        )
        let resolved = layoutTableCells(
            cells: descriptor.cells, columnWidths: solution.widths, alignments: descriptor.alignments,
            measure: measure, padding: padding
        )
        let raster = rasterizeTable(
            layout: resolved, gridColor: .tableGridLine, backgroundColor: .codeBlockBackground,
            padding: padding, scale: scale, formulaCache: formulaCache, fontProvider: fontProvider
        )
        guard let image = raster.image else { return nil }
        return TextBitmapArtifact(fragmentID: fragment.id, key: key, image: image, size: raster.size, codeBodyIdentity: nil)
    }
}

/// Rasterizes every `.mathBlock` fragment into one BGRA8888 premultiplied `CGImage`, mirroring
/// `rasterizeTableArtifacts`'s shape exactly. Re-derives the layout decision (formula vs.
/// literal-text fallback) from the original `MathBlockDescriptor` via `layoutMathBlock` -- the
/// same pure function `LayoutEngine`'s `.mathBlock` case already called, so the two can never
/// disagree on which branch applies (Section 3 cross-site consistency).
///
/// Always a full re-raster on every call, mirroring the table contract's "never an incremental
/// append, a change re-solves whole" -- matches MATH_RENDER_DESIGN.md's streaming behavior: "on
/// each token that completes a formula the block re-typesets — cheap, off-MainActor" (SwaTex
/// parse+layout is ~70µs uncached, ~100ns on a `FormulaCache` hit).
nonisolated func rasterizeMathArtifacts(
    table: NodeTable,
    fragments: [Fragment],
    scale: CGFloat,
    formulaCache: FormulaCache?,
    fontProvider: KaTeXFontProvider
) -> [TextBitmapArtifact] {
    let itemID = table.itemID
    let ordinals = table.leafOrdinals()
    return fragments.compactMap { fragment -> TextBitmapArtifact? in
        guard case .mathBlock = fragment.content,
              fragment.id >= 0, fragment.id < table.nodes.count,
              case .mathBlock(let descriptor) = table.nodes[fragment.id]
        else { return nil }
        let key = canonicalBlockKey(boxedItemID: itemID, fragment: fragment, logicalOrdinal: ordinals[fragment.id] ?? fragment.id)
        // `fragment.frame.width` is the card's pinned container width -- the same value
        // `LayoutEngine`'s `.mathBlock` case measured against, so the literal-fallback wrap
        // width and the formula/canvas centering base both agree with what was measured.
        let blockWidth = fragment.frame.width
        let mathLayout = layoutMathBlock(
            rawTeX: descriptor.rawTeX, font: descriptor.font, color: descriptor.color,
            width: blockWidth, cache: formulaCache,
            allowFormula: descriptor.lifecycle != .hot,
            measure: { d, w in TextMeasurementContext().measure(d, width: w) }
        )
        let raster = rasterizeMathBlock(mathLayout, blockWidth: blockWidth, scale: scale, fontProvider: fontProvider)
        guard let image = raster.image else { return nil }
        return TextBitmapArtifact(fragmentID: fragment.id, key: key, image: image, size: raster.size, codeBodyIdentity: nil)
    }
}
#endif
