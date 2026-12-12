// ShelfNodeTests.swift

import XCTest
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class ShelfNodeTests: XCTestCase {

    private struct App: Identifiable, Sendable {
        let id: Int
        let name: String
    }

    private func apps(_ ids: [Int]) -> [App] { ids.map { App(id: $0, name: "App \($0)") } }

    private func shelf(_ ids: [Int]) -> ShelfNode {
        ShelfNode(items: apps(ids), id: \.id) { app in
            VStackNode { TextNode(app.name) }
        }
    }

    private func descriptor(_ table: NodeTable, at index: Int = 0) -> ShelfDescriptor? {
        guard index < table.nodes.count, case .shelf(let d) = table.nodes[index] else { return nil }
        return d
    }

    private func cardIDs(_ d: ShelfDescriptor) -> [AnyHashable] {
        d.cards.map { ($0.itemID.base as! ShelfCardID).card }
    }

    // MARK: - Flatten shape

    func testFlatten_ProducesOneShelfLeafWithInnerCardTables() throws {
        let table = flatten(shelf([1, 2, 3]).shelfHeight(220), itemID: "feed")
        XCTAssertEqual(table.nodes.count, 1, "a shelf is one leaf in the parent table")
        let d = try XCTUnwrap(descriptor(table))
        XCTAssertEqual(d.cards.count, 3)
        XCTAssertEqual(d.height, 220)
        for card in d.cards {
            guard case .vstack = card.nodes[0] else { return XCTFail("card root must be the user's vstack") }
        }
    }

    func testFlatten_SingleCardNodeIsNotWrapped_MultipleAreStacked() throws {
        let multi = ShelfNode(items: apps([1]), id: \.id) { app in
            TextNode(app.name)
            TextNode("sub")
        }
        let d = try XCTUnwrap(descriptor(flatten(multi, itemID: "feed")))
        guard case .vstack = d.cards[0].nodes[0] else { return XCTFail("two nodes must be stacked") }
        let single = ShelfNode(items: apps([1]), id: \.id) { TextNode($0.name) }
        let s = try XCTUnwrap(descriptor(flatten(single, itemID: "feed")))
        guard case .text = s.cards[0].nodes[0] else { return XCTFail("one node must stay as is") }
    }

    func testFlatten_InsideVStack_ShelfKeyMatchesBlockContractKey() throws {
        let root = VStackNode {
            TextNode("header")
            shelf([1, 2])
        }
        let table = flatten(root, itemID: "feed")
        let d = try XCTUnwrap(descriptor(table, at: 2))
        let contract = try XCTUnwrap(table.blockRenderContract(
            at: 2, itemID: "feed", logicalOrdinal: table.leafOrdinals()[2]))
        XCTAssertEqual(d.shelfKey, contract.key)
    }

    func testFlatten_RenderIDDrivesShelfKey() throws {
        let table = flatten(shelf([1]).renderID("row-shelf"), itemID: "feed")
        let d = try XCTUnwrap(descriptor(table))
        XCTAssertEqual(d.shelfKey, BlockKey(itemID: "feed", blockID: BlockID("row-shelf")))
        XCTAssertEqual(table.blockID(at: 0), BlockID("row-shelf"))
    }

    // MARK: - Fixed height

    #if canImport(UIKit)
    func testParentGeometryIsFixedRegardlessOfCardCount() async throws {
        let pool = TextMeasurementPool()
        var heights: [CGFloat] = []
        for count in [0, 1, 5, 200] {
            let table = flatten(shelf(Array(0..<count)).shelfHeight(220), itemID: "feed")
            let layout = await measureNode(table, nodeIndex: 0, width: 375, textPool: pool)
            heights.append(layout.totalFrame.height)
            XCTAssertEqual(layout.totalFrame.width, 375, "shelf spans the full cell width")
            let contract = try XCTUnwrap(table.blockRenderContract(at: 0, itemID: "feed"))
            guard case .spacer(let h) = contract.geometry else { return XCTFail("fixed-height geometry expected") }
            XCTAssertEqual(h, 220)
        }
        XCTAssertEqual(Set(heights), [220])
    }

    #endif

    func testCardChangeKeepsParentLayoutHash_ChangesAppearanceHash() {
        let a = flatten(shelf([1, 2]), itemID: "feed")
        let b = flatten(shelf([1, 2, 3]), itemID: "feed")
        XCTAssertEqual(a.layoutHash, b.layoutHash, "card count must not reflow the parent")
        XCTAssertNotEqual(a.appearanceHash, b.appearanceHash)
        let c = flatten(shelf([1, 2]).shelfHeight(300), itemID: "feed")
        XCTAssertNotEqual(a.layoutHash, c.layoutHash)
    }

    // MARK: - Modifiers

    func testModifiersAreCapturedOnDescriptor() throws {
        let node = shelf([1]).shelfHeight(220).cardWidth(120).snap(.leadingBoundary).prefetch(ahead: 6)
        let d = try XCTUnwrap(descriptor(flatten(node, itemID: "feed")))
        XCTAssertEqual(d.height, 220)
        XCTAssertEqual(d.cardWidth, 120)
        XCTAssertEqual(d.snap, .leadingBoundary)
        XCTAssertEqual(d.prefetchAhead, 6)
    }

    func testDefaults() throws {
        let d = try XCTUnwrap(descriptor(flatten(shelf([1]), itemID: "feed")))
        XCTAssertEqual(d.cardWidth, 160)
        XCTAssertEqual(d.snap, .continuous)
    }

    // MARK: - Card identity

    func testCardKeysAreStableUnderInsertAndAppend() throws {
        let base = try XCTUnwrap(descriptor(flatten(shelf([10, 20, 30]), itemID: "feed")))
        let inserted = try XCTUnwrap(descriptor(flatten(shelf([5, 10, 20, 30, 40]), itemID: "feed")))
        XCTAssertEqual(cardIDs(base), [10, 20, 30].map { AnyHashable($0) })
        XCTAssertEqual(cardIDs(inserted), [5, 10, 20, 30, 40].map { AnyHashable($0) })
        for (a, b) in zip(base.cards, inserted.cards.dropFirst()) {
            XCTAssertEqual(a.itemID, b.itemID, "same card id must keep the same table itemID")
        }
        XCTAssertEqual((base.cards[0].itemID.base as! ShelfCardID).shelf, base.shelfKey)
    }

    #if canImport(UIKit)
    func testCardsMeasureAtCardWidth() async throws {
        let d = try XCTUnwrap(descriptor(flatten(shelf([1]).cardWidth(160), itemID: "feed")))
        let layout = await measureNode(d.cards[0], nodeIndex: 0, width: d.cardWidth, textPool: TextMeasurementPool())
        XCTAssertLessThanOrEqual(layout.totalFrame.width, 160)
        XCTAssertGreaterThan(layout.totalFrame.height, 0)
    }
    #endif

    // MARK: - Non-shelf content unchanged

    func testNonShelfFlattenHasNoShelfNodes() {
        let table = flatten(VStackNode { TextNode("a"); AsyncImageNode(url: nil, aspectRatio: 1) }, itemID: "x")
        for kind in table.nodes { if case .shelf = kind { XCTFail("unexpected shelf") } }
        XCTAssertEqual(table.nodes.count, 3)
    }

    // MARK: - Mount (no host yet: renders as empty fixed-height space)

    #if canImport(UIKit)
    func testFeedWithShelfMountsWithoutCrashing() {
        let feed = FeedScrollView<App>(environment: RenderEnvironment(), frame: CGRect(x: 0, y: 0, width: 375, height: 812))
        feed.cellBuilder = { app in
            VStackNode {
                TextNode(app.name)
                ShelfNode(items: [1, 2, 3].map { App(id: $0, name: "c\($0)") }, id: \.id) { card in
                    VStackNode { TextNode(card.name) }
                }.shelfHeight(200)
            }
        }
        feed.items = apps(Array(0..<10))
        feed.layoutSubviews()
        feed.contentOffset = CGPoint(x: 0, y: 400)
        feed.layoutSubviews()
        XCTAssertEqual(feed.items.count, 10)
    }
    #endif
}
