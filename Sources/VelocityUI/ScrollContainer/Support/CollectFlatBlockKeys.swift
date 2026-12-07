// CollectFlatBlockKeys.swift

import Foundation

/// Emits just the BlockKeys for the flat-vstack-of-leaves shape `flatBlocks` recognizes,
/// without building any `Block`/`Fragment`/`ResolvedLayout` — scroll-path bookkeeping needs
/// only the keys, and a full `Block` alloc on every keep-range crossing during a fling would
/// violate the zero-allocation scroll-path invariant. Mirrors `flatBlocks`' guards exactly.
/// Returns `true` when it inserted the full flat key set, `false` on a non-flat shape.
///
/// A code block's header/body rasters live under their own `codePartID(..., part:)` keys
/// (`codePartID(..., part: .codeBody)`), separate from the block's own key — those
/// part keys must also be emitted here or `updateVisibleCells` never demotes/evicts them when
/// the block leaves the visible range.
@discardableResult
nonisolated func collectFlatBlockKeys(
    for table: NodeTable, boxedItemID itemID: AnyHashable, into keys: inout Set<BlockKey>
) -> Bool {
    guard !table.nodes.isEmpty, case .vstack = table.nodes[0] else { return false }
    let childIndices = table.children(of: 0)
    guard !childIndices.isEmpty, childIndices.count == table.nodes.count - 1 else { return false }
    // Validate the whole shape is flat first, without touching `keys` — a nested container
    // found partway through must bail without partially mutating the caller's accumulator.
    for nodeIndex in childIndices where !table.isBlockLeaf(at: nodeIndex) { return false }
    let ordinals = table.leafOrdinals()
    for nodeIndex in childIndices {
        let ownerBlockID = table.blockID(at: nodeIndex)
        let key = BlockKey(boxedItemID: itemID, index: ordinals[nodeIndex] ?? nodeIndex, blockID: ownerBlockID)
        keys.insert(key)
        if case .codeBlock = table.nodes[nodeIndex] {
            keys.insert(BlockKey(boxedItemID: itemID, index: 0, blockID: codePartID(owner: ownerBlockID, nodeIndex: nodeIndex, part: .codeHeader)))
            keys.insert(BlockKey(boxedItemID: itemID, index: 0, blockID: codePartID(owner: ownerBlockID, nodeIndex: nodeIndex, part: .codeBody)))
        }
    }
    return true
}
