// CodeBodyLayerContent.swift

#if canImport(UIKit)
import UIKit

/// One immutable raster covering a contiguous run of code-body lines. `identity` tags it with
/// the block's theme/scale and its line range; `nil` for plain (non-code) tiles.
struct CodeBodyChunk: @unchecked Sendable {
    let image: CGImage?
    let size: CGSize
    let identity: TileIdentity<CodeBodyRasterIdentity>?

    init(image: CGImage?, size: CGSize, identity: TileIdentity<CodeBodyRasterIdentity>? = nil) {
        self.image = image
        self.size = size
        self.identity = identity
    }
}

/// Ordered chunk list plus an optional tail raster, as one mountable code-body (or tiled
/// paragraph) content. `CGImage` is immutable; this value only transports pixels across tasks.
struct CodeBodyLayerContent: @unchecked Sendable {
    let chunks: [CodeBodyChunk]
    let tailImage: CGImage?
    let tailSize: CGSize
    let chunksSize: CGSize

    /// `chunksSize` defaults to scanning `chunks`; pass it when the caller already knows it.
    init(chunks: [CodeBodyChunk], tailImage: CGImage?, tailSize: CGSize, chunksSize: CGSize? = nil) {
        self.chunks = chunks
        self.tailImage = tailImage
        self.tailSize = tailSize
        self.chunksSize = chunksSize ?? CGSize(
            width: chunks.map(\.size.width).max() ?? 0,
            height: chunks.reduce(0) { $0 + $1.size.height }
        )
    }

    var totalSize: CGSize {
        CGSize(width: max(chunksSize.width, tailSize.width), height: chunksSize.height + tailSize.height)
    }
}
#endif
