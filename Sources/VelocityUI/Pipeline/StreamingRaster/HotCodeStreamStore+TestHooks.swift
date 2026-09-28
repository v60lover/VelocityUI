// HotCodeStreamStore+TestHooks.swift

#if canImport(UIKit) && canImport(XCTest)
import UIKit

extension HotCodeStreamStore {
    /// Whether line `lineIndex`'s raw per-line tile is still resident for `key`. `nil` when the
    /// key has no entry or the index is out of range. Verifies VelocityUI-ln1g.9.2's release of
    /// redundant per-line tiles once their sealed chunk is frozen and fully colorized.
    func _tileIsResident(for key: BlockKey, lineIndex: Int) -> Bool? {
        guard let state = entries[key], lineIndex >= 0, lineIndex < state.tiles.count else { return nil }
        return state.tiles[lineIndex] != nil
    }

    /// `hotChunkStartIndex` for `key` -- the boundary between frozen `sealedChunks` and the
    /// still-growing hot chunk. `nil` when the key has no entry.
    func _hotChunkStartIndex(for key: BlockKey) -> Int? {
        entries[key]?.hotChunkStartIndex
    }
}
#endif
