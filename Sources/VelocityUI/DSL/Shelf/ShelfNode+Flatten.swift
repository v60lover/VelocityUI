// ShelfNode+Flatten.swift

import Foundation

extension ShelfNode {
    /// Flattens every card into its own `NodeTable`; no `any RenderNode` survives in the result.
    @MainActor
    func makeDescriptor(
        shelfKey: BlockKey,
        contentSizeCategory: VContentSizeCategory
    ) -> ShelfDescriptor {
        let tables = cards.map { card in
            flatten(
                card.root,
                itemID: ShelfCardID(shelf: shelfKey, boxedCard: card.id),
                contentSizeCategory: contentSizeCategory
            )
        }
        return ShelfDescriptor(
            shelfKey: shelfKey, cards: tables,
            height: height, cardWidth: cardWidth, spacing: spacing,
            snap: snap, prefetchAhead: prefetchAhead,
            layoutHash: layoutHash, appearanceHash: appearanceHash)
    }
}
