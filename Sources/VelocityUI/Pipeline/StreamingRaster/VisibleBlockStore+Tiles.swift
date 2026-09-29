// VisibleBlockStore+Tiles.swift

import CoreGraphics

extension VisibleBlockStore {
    /// Tile bitmap `k` of `block`, resident only. A hit does not touch the frozen tier.
    func tileBitmap(of block: BlockKey, _ k: Int) -> CGImage? {
        state.withLock { $0.entries[block.tile(k)]?.bitmap }
    }

    /// Moves `block`'s resident tiles that left the demand window to the evictable cache, so a
    /// long paragraph scrolled through keeps only the tiles near the viewport resident.
    func demoteTiles(of block: BlockKey, outside demand: Range<Int>, to cache: FrozenBitmapStore) {
        let leaving = state.withLock { st -> [(BlockKey, Entry)] in
            var moved: [(BlockKey, Entry)] = []
            for k in st.tilesByBlock[block] ?? [] where !demand.contains(k) {
                let key = block.tile(k)
                guard let entry = st.entries.removeValue(forKey: key) else { continue }
                st.currentByteTotal -= entry.cost
                st.tilesByBlock[block]?.remove(k)
                moved.append((key, entry))
            }
            if st.tilesByBlock[block]?.isEmpty == true { st.tilesByBlock.removeValue(forKey: block) }
            return moved
        }
        for (key, entry) in leaving {
            cache.store(entry.bitmap, size: entry.size, cost: entry.cost, for: key, codeBodyIdentity: entry.codeBodyIdentity)
        }
    }

    /// Tile keys resident for `block`, ascending.
    func residentTileIndices(of block: BlockKey) -> [Int] {
        state.withLock { ($0.tilesByBlock[block] ?? []).sorted() }
    }

    /// Point size of any resident tile of `block`, else `nil`.
    func anyTileSize(of block: BlockKey) -> CGSize? {
        state.withLock { st in st.tilesByBlock[block]?.first.flatMap { st.entries[block.tile($0)]?.size } }
    }
}
