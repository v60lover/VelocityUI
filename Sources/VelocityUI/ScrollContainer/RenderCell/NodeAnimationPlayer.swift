// NodeAnimationPlayer.swift

#if canImport(UIKit)
import UIKit

/// Decides when a node's `.animation(_:trigger:)` plays. Remembers the last trigger per block
/// beyond cell recycle, so first sight and scroll-back never play; only a changed trigger does.
@MainActor
public final class NodeAnimationPlayer {
    nonisolated let store: LiveLayerStore

    public nonisolated convenience init() {
        self.init(store: LiveLayerStore())
    }

    nonisolated init(store: LiveLayerStore) {
        self.store = store
    }

    /// Plays every changed trigger of `table` on `cell`. Call for an on-screen cell showing the
    /// item of `table`, passing the current table: cached fragments can carry an old trigger.
    func sync(cell: RenderCell, table: NodeTable) {
        guard let animations = table.animations else { return }
        let itemID = table.itemID
        for (index, binding) in animations.enumerated() {
            guard let binding else { continue }
            let key = BlockKey(boxedItemID: itemID, index: index, blockID: table.blockID(at: index))
            // The trigger is recorded even when the layer is missing, so it cannot play late.
            if store.shouldPlayOnce(key, trigger: binding.trigger) {
                cell.playNodeAnimation(binding.animation, nodeIndex: index)
            }
        }
    }
}
#endif
