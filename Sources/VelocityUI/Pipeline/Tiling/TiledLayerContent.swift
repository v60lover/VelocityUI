// TiledLayerContent.swift

#if canImport(UIKit)
import UIKit

/// One immutable raster covering a horizontal band of a tall text block. `image` is `nil` for a
/// blank spacer that keeps the stack at the block's full height.
struct TileChunk: @unchecked Sendable {
    let image: CGImage?
    let size: CGSize
}

/// Ordered tiles of one tall paragraph, stacked from y = 0. `CGImage` is immutable; this value
/// only transports pixels across tasks.
struct TiledLayerContent: @unchecked Sendable {
    let chunks: [TileChunk]
    /// Whole-block size the chunks stack up to.
    let size: CGSize
}
#endif
