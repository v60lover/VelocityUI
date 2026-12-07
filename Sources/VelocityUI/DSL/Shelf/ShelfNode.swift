// ShelfNode.swift

import Foundation
import CoreGraphics

/// A horizontally scrolling row of cards inside a feed cell.
///
/// The shelf always occupies a fixed-height, full-width region, so adding cards never changes
/// the parent's height. Cards are keyed by the `id` key path, never by position. Cards measure
/// at `cardWidth`. Use `.renderID(_:)` for a stable shelf key across reorders; `.frame()` and
/// `.action()` are not supported.
public struct ShelfNode: RenderNode {
    struct Card: @unchecked Sendable {
        // `id` is only set from a `Hashable & Sendable` value (see `init`).
        let id: AnyHashable
        let root: any RenderNode
    }

    let cards: [Card]
    var height: CGFloat = 160
    var cardWidth: CGFloat = 160
    var spacing: CGFloat = 8
    var snap: ShelfSnap = .continuous
    var prefetchAhead = 4

    /// `card` returns the card's nodes; more than one is stacked vertically, leading-aligned.
    public init<Item, ID: Hashable & Sendable>(
        items: [Item],
        id: KeyPath<Item, ID>,
        @RenderNodeBuilder card: (Item) -> [any RenderNode]
    ) {
        var seen = Set<AnyHashable>()
        cards = items.map { item in
            let cardID = AnyHashable(item[keyPath: id])
            assert(seen.insert(cardID).inserted, "ShelfNode: duplicate card id \(cardID)")
            let nodes = card(item)
            let root: any RenderNode = nodes.count == 1
                ? nodes[0]
                : VStackNode(alignment: .leading, spacing: 0) { nodes }
            return Card(id: cardID, root: root)
        }
    }

    public var layoutHash: Int { ShelfNode.layoutHash(height: height) }

    public var appearanceHash: Int {
        var h = Hasher()
        h.combine(height)
        h.combine(cardWidth)
        h.combine(spacing)
        h.combine(snap)
        h.combine(prefetchAhead)
        for card in cards {
            h.combine(card.id)
            h.combine(card.root.layoutHash)
            h.combine(card.root.appearanceHash)
        }
        return h.finalize()
    }

    static func layoutHash(height: CGFloat) -> Int {
        var h = Hasher()
        h.combine("ShelfNode")
        h.combine(height)
        return h.finalize()
    }
}

// MARK: - Modifiers

extension ShelfNode {
    /// Height of the shelf region in the parent cell. Default 160.
    public func shelfHeight(_ height: CGFloat) -> ShelfNode {
        var copy = self
        copy.height = max(0, height)
        return copy
    }

    /// Width every card is measured and laid out at. Default 160.
    public func cardWidth(_ width: CGFloat) -> ShelfNode {
        var copy = self
        copy.cardWidth = max(1, width)
        return copy
    }

    /// Rest behavior after a drag. Default `.continuous`.
    public func snap(_ snap: ShelfSnap) -> ShelfNode {
        var copy = self
        copy.snap = snap
        return copy
    }

    /// Extra cards warmed beyond those covering the viewport when the shelf nears the screen.
    public func prefetch(ahead count: Int) -> ShelfNode {
        var copy = self
        copy.prefetchAhead = max(0, count)
        return copy
    }
}
