// FrozenBitmapStore+Tiles.swift

import CoreGraphics

extension FrozenBitmapStore {
    /// Point size of any cached tile of `block`, else `nil`. Does not bump recency.
    func anyTileSize(of block: BlockKey) -> CGSize? {
        state.withLock { st in st.tilesByBlock[block]?.first.flatMap { st.entries[block.tile($0)]?.size } }
    }
}
