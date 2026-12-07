// ShelfCardID.swift

/// Item id of one inner card: the shelf's stable key plus the card's own stable id, never its
/// position. Used as the `itemID` of each card's `NodeTable`, so card block keys stay unique
/// across shelves and survive card reordering.
///
/// `@unchecked Sendable`: `card` is only ever set from a `Hashable & Sendable` value (see `init`).
struct ShelfCardID: Hashable, @unchecked Sendable {
    let shelf: BlockKey
    let card: AnyHashable

    init(shelf: BlockKey, card: some Hashable & Sendable) {
        self.shelf = shelf
        self.card = AnyHashable(card)
    }

    init(shelf: BlockKey, boxedCard: AnyHashable) {
        self.shelf = shelf
        self.card = boxedCard
    }
}
