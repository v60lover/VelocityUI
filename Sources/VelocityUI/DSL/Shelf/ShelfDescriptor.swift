// ShelfDescriptor.swift

import CoreGraphics

/// Flattened shelf: a fixed-height, full-width region in the parent cell plus the cards' own
/// tables. Parent geometry depends on `height` only, never on `cards.count`.
///
/// Each card table's `itemID` is a `ShelfCardID(shelf: shelfKey, card: <the DSL id>)`, so card
/// identity never depends on position.
public struct ShelfDescriptor: Sendable {
    /// Key of the shelf block in the parent table. Same key `blockRenderContract` yields for it.
    public let shelfKey: BlockKey
    public let cards: [NodeTable]
    public let height: CGFloat
    public let cardWidth: CGFloat
    public let spacing: CGFloat
    public let snap: ShelfSnap
    public let prefetchAhead: Int
    /// Covers `height` only, so card edits never relayout the parent.
    public let layoutHash: Int
    /// Covers card identity and content.
    public let appearanceHash: Int
}
