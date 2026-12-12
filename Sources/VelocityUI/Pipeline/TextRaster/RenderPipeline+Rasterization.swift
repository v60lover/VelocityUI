// RenderPipeline+Rasterization.swift

import CoreGraphics

/// One rasterized text bitmap, keyed for `BitmapCache`. Declared outside the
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
    /// Set when `image` is one tile of a tall paragraph, not the whole block.
    let tile: TextTileSlice?

    init(
        fragmentID: Int, key: BlockKey, image: CGImage, size: CGSize, tile: TextTileSlice? = nil
    ) {
        self.fragmentID = fragmentID
        self.key = key
        self.image = image
        self.size = size
        self.tile = tile
    }

    /// Where `BitmapCache` keeps this bitmap: the block key, or its tile key.
    var storageKey: BlockKey { tile.map { key.tile($0.index) } ?? key }

    func rekeyed(to newKey: BlockKey) -> TextBitmapArtifact {
        TextBitmapArtifact(
            fragmentID: fragmentID, key: newKey, image: image, size: size, tile: tile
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

/// Width a text node wraps at inside a column: its `maxWidthFraction` of the column, minus bubble
/// padding. Raster and selection both call this so their line breaks cannot disagree.
nonisolated func textWrapWidth(_ descriptor: TextDescriptor, columnWidth: CGFloat) -> CGFloat {
    let padding = descriptor.backgroundChrome?.padding ?? .zero
    return max(0, columnWidth * CGFloat(descriptor.maxWidthFraction) - padding.leading - padding.trailing)
}

/// Rasterizes one text fragment at its wrap width; the frame size is the measured size.
nonisolated func rasterizeTextFragment(
    _ descriptor: TextDescriptor,
    frameSize: CGSize,
    layoutWidth: CGFloat,
    scale: CGFloat
) -> (image: CGImage?, size: CGSize) {
    let wrapWidth = textWrapWidth(descriptor, columnWidth: layoutWidth)
    let image = rasterizeText(descriptor, layoutWidth: wrapWidth, outputSize: frameSize, scale: scale)
    return (image, image.map { textBitmapPointSize($0, scale: scale) } ?? frameSize)
}

/// Rasterizes every text fragment. A tall paragraph is drawn tile by tile, only the demanded
/// tiles not already stored in `reusableFrom`.
nonisolated func rasterizeTextArtifacts(
    table: NodeTable,
    fragments: [Fragment],
    layoutWidth: CGFloat,
    scale: CGFloat,
    reusableFrom: BitmapCache?,
    tileDemand: TextTileDemand = .leading
) -> [TextBitmapArtifact] {
    let itemID = table.itemID
    let ordinals = table.leafOrdinals()
    return fragments.flatMap { fragment -> [TextBitmapArtifact] in
        guard case .text(let descriptor) = fragment.content else { return [] }
        let layoutWidth = fragment.textColumnWidth ?? layoutWidth
        let key = canonicalBlockKey(boxedItemID: itemID, fragment: fragment, logicalOrdinal: ordinals[fragment.id] ?? fragment.id)
        if let grid = TextTileGrid(blockHeight: fragment.frame.height, scale: scale), descriptor.ruleColor == nil {
            return rasterizeTiledTextArtifacts(
                descriptor, fragment: fragment, key: key, grid: grid, layoutWidth: layoutWidth, scale: scale,
                indices: tileDemand.indices(forFragment: fragment.id, grid: grid).filter { reusableFrom?.bitmap(for: key.tile($0)) == nil }
            )
        }
        let (image, size) = rasterizeTextFragment(
            descriptor, frameSize: fragment.frame.size, layoutWidth: layoutWidth, scale: scale
        )
        guard let image else { return [] }
        return [TextBitmapArtifact(fragmentID: fragment.id, key: key, image: image, size: size)]
    }
}

/// Tile artifacts of one tall paragraph for `indices`. Empty when nothing is demanded or the
/// tile draw fails; the reader then reports the tiles missing and repair retries.
private nonisolated func rasterizeTiledTextArtifacts(
    _ descriptor: TextDescriptor, fragment: Fragment, key: BlockKey, grid: TextTileGrid,
    layoutWidth: CGFloat, scale: CGFloat, indices: [Int]
) -> [TextBitmapArtifact] {
    guard !indices.isEmpty,
          let raster = rasterizeTextTiles(
              descriptor, layoutWidth: textWrapWidth(descriptor, columnWidth: layoutWidth),
              outputSize: fragment.frame.size, scale: scale, grid: grid, tileIndices: indices
          )
    else { return [] }
    return raster.tiles.map { tile in
        TextBitmapArtifact(
            fragmentID: fragment.id, key: key, image: tile.image,
            size: textBitmapPointSize(tile.image, scale: scale),
            tile: TextTileSlice(index: tile.index, blockSize: raster.canvasSize)
        )
    }
}
#endif
