// TextTileGrid.swift

import CoreGraphics

/// Fixed-height point bands a tall text raster is cut into. The height depends only on `scale`
/// (whole points, so seams land on whole pixel rows), never on width, so hot, seal, cold and
/// repair rasters of one block always agree on tile `k`.
struct TextTileGrid: Sendable, Equatable {
    /// Pixel rows in one standard tile (about 1 MB at phone widths).
    static let rowsPerTile = 256
    /// A block up to this many tiles tall stays one image; taller blocks are always tiled.
    static let wholeBlockTileLimit = 4

    let pointHeight: CGFloat
    let scale: CGFloat
    let blockHeight: CGFloat

    /// `nil` for a fractional scale: seams cannot land on whole pixel rows there.
    static func standardPointHeight(scale: CGFloat) -> CGFloat? {
        guard scale >= 1, scale == scale.rounded() else { return nil }
        return max(1, (CGFloat(rowsPerTile) / scale).rounded(.down))
    }

    init(pointHeight: CGFloat, scale: CGFloat, blockHeight: CGFloat) {
        self.pointHeight = pointHeight
        self.scale = scale
        self.blockHeight = blockHeight
    }

    /// `nil` when the block is small enough to stay one image, or the scale is fractional.
    init?(blockHeight: CGFloat, scale: CGFloat) {
        guard let height = Self.standardPointHeight(scale: scale),
              blockHeight > height * CGFloat(Self.wholeBlockTileLimit)
        else { return nil }
        self.init(pointHeight: height, scale: scale, blockHeight: blockHeight)
    }

    var count: Int {
        guard pointHeight > 0, blockHeight > 0 else { return 0 }
        return Int((blockHeight / pointHeight).rounded(.up))
    }

    func bandHeight(ofTile k: Int) -> CGFloat {
        min(pointHeight, blockHeight - CGFloat(k) * pointHeight)
    }

    /// Every tile's whole-point extent, sorted and contiguous, as `visibleTileIndices` expects.
    var tileRanges: [TileRange] {
        let total = Int(blockHeight.rounded(.up))
        let step = Int(pointHeight)
        return (0..<count).map { k in
            TileRange(lowerBound: min(total, k * step), upperBound: min(total, (k + 1) * step))
        }
    }

    /// Tiles touching block-local points `[top, bottom)`; empty when the span misses the block.
    func tiles(intersecting top: CGFloat, _ bottom: CGFloat) -> Range<Int> {
        let lower = max(0, Int(top.rounded(.down)))
        let upper = max(lower, Int(bottom.rounded(.up)))
        return visibleTileIndices(tileRanges: tileRanges, visibleExtent: TileRange(lowerBound: lower, upperBound: upper))
    }

    /// Pixel rows tile `k` covers in a full-block image `imageHeight` rows tall.
    func pixelRows(ofTile k: Int, imageHeight: Int) -> TileRange {
        let top = min(imageHeight, Int((CGFloat(k) * pointHeight * scale).rounded()))
        let bottom = min(imageHeight, Int((CGFloat(k + 1) * pointHeight * scale).rounded()))
        return TileRange(lowerBound: top, upperBound: max(top, bottom))
    }
}

/// Which tiles of which fragments a cold or repair raster should draw.
enum TextTileDemand: Sendable {
    /// First tile of every tiled fragment -- the prefetch default, no viewport known yet.
    case leading
    /// Explicit tile indices per fragment id; a tiled fragment without an entry draws nothing.
    case tiles([Int: [Int]])

    func indices(forFragment id: Int, grid: TextTileGrid) -> [Int] {
        switch self {
        case .leading: return grid.count > 0 ? [0] : []
        case .tiles(let map): return (map[id] ?? []).filter { $0 >= 0 && $0 < grid.count }
        }
    }
}
