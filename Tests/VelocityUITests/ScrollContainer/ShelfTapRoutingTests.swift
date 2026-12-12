// ShelfTapRoutingTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

/// Taps inside shelf cards route through the feed's existing `onNodeTap` / `onTap`.
@MainActor
final class ShelfTapRoutingTests: XCTestCase {

    private struct Row: Identifiable, Sendable {
        let id: Int
        var isShelf: Bool { id == 1 }
    }

    private func makeEnvironment(surfaceCapacity: Int = 2) -> RenderEnvironment {
        let dc = DimensionCache()
        let videoPrep = VideoPreparationActor()
        return RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(dimensionCache: dc), gifActor: GIFActor(),
            videoController: VideoController(videoPreparation: videoPrep),
            videoPreparation: videoPrep, bitmapCache: BitmapCache(),
            shelfPoolCapacity: 3, shelfSurfacePoolCapacity: surfaceCapacity)
    }

    private func makeFeed(env: RenderEnvironment) -> FeedScrollView<Row> {
        let feed = FeedScrollView<Row>(environment: env, frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        feed.cellBuilder = { row in
            if row.isShelf {
                return VStackNode {
                    TextNode("Shelf")
                    ShelfNode(items: Array(0..<20), id: \.self) { card in
                        VStackNode { TextNode("Card \(card)").action("card-\(card)") }
                    }.shelfHeight(160).cardWidth(120)
                }
            }
            return AsyncImageNode(url: nil, aspectRatio: 3.5)
        }
        feed.items = (0..<4).map { Row(id: $0) }
        return feed
    }

    private func settle(_ feed: FeedScrollView<Row>, _ message: String, until condition: () -> Bool) async {
        var spins = 0
        while !condition() && spins < 100_000 {
            feed.layoutSubviews()
            await Task.yield()
            spins += 1
        }
        XCTAssertTrue(condition(), message)
    }

    /// Waits until the shelf is hosted and cards `0..<cards` have committed layouts (each is tagged).
    private func readyHost(_ feed: FeedScrollView<Row>, cards: Int = 1) async -> ShelfHost? {
        await settle(feed, "shelf hosted with committed layouts for cards 0..<\(cards)") {
            guard let host = feed.shelves.hosts.values.first else { return false }
            return (0..<cards).allSatisfy { card in
                host.controller.actionHit(atContentPoint: CGPoint(x: CGFloat(card) * 128 + 5, y: 5)) != nil
            }
        }
        return feed.shelves.hosts.values.first
    }

    private func unwrappedHost(_ feed: FeedScrollView<Row>, cards: Int = 1) async throws -> ShelfHost {
        let host = await readyHost(feed, cards: cards)
        return try XCTUnwrap(host)
    }

    /// Point in feed content space at `dx` from the shelf's left edge and `dy` from its top.
    private func point(_ host: ShelfHost, dx: CGFloat, dy: CGFloat) -> CGPoint {
        CGPoint(x: host.frame.minX + dx, y: host.frame.minY + dy)
    }

    func testTapOnTaggedCardsFiresOnNodeTapWithCorrectCard() async throws {
        let feed = makeFeed(env: makeEnvironment())
        let host = try await unwrappedHost(feed, cards: 2)
        var nodeTaps: [(Int, ActionID, CGRect)] = []
        var rowTaps = 0
        feed.onNodeTap = { item, id, rect in nodeTaps.append((item.id, id, rect)) }
        feed.onTap = { _, _ in rowTaps += 1 }

        feed.handleTap(at: point(host, dx: 10, dy: 5))
        feed.handleTap(at: point(host, dx: 10 + 128, dy: 5))
        XCTAssertEqual(nodeTaps.map { $0.1 }, [ActionID("card-0"), ActionID("card-1")])
        guard nodeTaps.count == 2 else { return }
        XCTAssertEqual(nodeTaps.map { $0.0 }, [1, 1], "outer row item is reported")
        XCTAssertEqual(rowTaps, 0)
        XCTAssertEqual(nodeTaps[1].2.minX - nodeTaps[0].2.minX, 128, accuracy: 0.5, "frames are one card step apart")
    }

    func testTapOnUncommittedCardFallsThroughToRowTapWithoutCrashing() async throws {
        let env = makeEnvironment()
        let feed = makeFeed(env: env)
        let host = try await unwrappedHost(feed, cards: 2)
        // Drop card 1's layout-cache copy and then its ring entry: the state of a not-yet-committed
        // card. The ring drop comes last, with no suspension before the taps, so an in-flight shelf
        // pipeline task cannot re-commit the card in between.
        await env.layoutCache.invalidateAll()
        host.controller.slot.workingRange.invalidate(at: 1)
        XCTAssertNil(host.controller.actionHit(atContentPoint: CGPoint(x: 133, y: 5)))
        var nodeTaps = 0
        var rowTaps = 0
        feed.onNodeTap = { _, _, _ in nodeTaps += 1 }
        feed.onTap = { _, _ in rowTaps += 1 }
        feed.handleTap(at: point(host, dx: 10 + 128, dy: 5))
        XCTAssertEqual(nodeTaps, 0)
        XCTAssertEqual(rowTaps, 1, "an uncommitted card has no tags yet, so the tap is the row's")
    }

    func testActionHitAfterShrinkingCardsDoesNotIndexPastTheEnd() async throws {
        let feed = makeFeed(env: makeEnvironment())
        let c = try await unwrappedHost(feed, cards: 2).controller
        c.setTables(Array(c.tables.prefix(1)))
        XCTAssertNil(c.actionHit(atContentPoint: CGPoint(x: 133, y: 5)))
        XCTAssertNil(c.cardIndex(atContentX: 133))
        XCTAssertNotNil(c.actionHit(atContentPoint: CGPoint(x: 5, y: 5)))
    }

    func testUntaggedCardAreaAndGapFireRowOnTap() async throws {
        let feed = makeFeed(env: makeEnvironment())
        let host = try await unwrappedHost(feed)
        var nodeTaps = 0
        var rowTaps: [(Int, CGRect)] = []
        feed.onNodeTap = { _, _, _ in nodeTaps += 1 }
        feed.onTap = { item, rect in rowTaps.append((item.id, rect)) }

        feed.handleTap(at: point(host, dx: 10, dy: 150))
        feed.handleTap(at: point(host, dx: 124, dy: 5))
        XCTAssertEqual(nodeTaps, 0)
        XCTAssertEqual(rowTaps.map { $0.0 }, [1, 1])
        XCTAssertEqual(rowTaps[0].1, feed.convert(try XCTUnwrap(feed.frameMap[1]), to: nil))
    }

    func testTapTracksCardAfterHorizontalScroll() async throws {
        let feed = makeFeed(env: makeEnvironment())
        let host = try await unwrappedHost(feed)
        let surface = try XCTUnwrap(host.controller.surface)
        surface.setOffsetX(250)
        await settle(feed, "card 2 mounted at the new offset") { host.controller.visibleCells[2] != nil }
        await settle(feed, "card 2 layout committed") {
            host.controller.actionHit(atContentPoint: CGPoint(x: 260, y: 5)) != nil
        }
        var hits: [(ActionID, CGRect)] = []
        feed.onNodeTap = { _, id, rect in hits.append((id, rect)) }

        // Card 2 spans content x 256..<376; at offset 250 it starts 6pt into the viewport.
        feed.handleTap(at: point(host, dx: 10, dy: 5))
        XCTAssertEqual(hits.first?.0, ActionID("card-2"))
        let expectedX = host.frame.minX + 256 - 250
        XCTAssertEqual(hits.first?.1.minX ?? -1, feed.convert(CGPoint(x: expectedX, y: 0), to: nil).x, accuracy: 0.5,
                       "window frame reflects the current horizontal offset")
    }

    func testSurfaceTapRoutesThroughSameResolver() async throws {
        let feed = makeFeed(env: makeEnvironment())
        let host = try await unwrappedHost(feed)
        let surface = try XCTUnwrap(host.controller.surface)
        var ids: [ActionID] = []
        feed.onNodeTap = { _, id, _ in ids.append(id) }
        surface.onTap?(point(host, dx: 10, dy: 5))
        XCTAssertEqual(ids, [ActionID("card-0")])
    }

    func testShelfWithoutSurfaceStillRoutesTaps() async throws {
        let feed = makeFeed(env: makeEnvironment())
        let host = try await unwrappedHost(feed)
        // Same state the pool leaves a victim in when it reclaims the surface.
        host.controller.surfaceWasReclaimed(offsetX: 130)
        XCTAssertNil(host.controller.surface, "no surface: shelf is shown by its clip view")
        await settle(feed, "card 1 layout committed") {
            host.controller.actionHit(atContentPoint: CGPoint(x: 135, y: 5)) != nil
        }
        var ids: [ActionID] = []
        feed.onNodeTap = { _, id, _ in ids.append(id) }
        feed.handleTap(at: point(host, dx: 10, dy: 5))
        XCTAssertEqual(ids, [ActionID("card-1")], "offset 130 puts card 1 under x = 10")
    }

    func testTapOutsideShelvesIsUnchanged() async throws {
        let feed = makeFeed(env: makeEnvironment())
        _ = await readyHost(feed)
        var rowTaps: [Int] = []
        var nodeTaps = 0
        feed.onTap = { item, _ in rowTaps.append(item.id) }
        feed.onNodeTap = { _, _, _ in nodeTaps += 1 }
        let top = try XCTUnwrap(feed.frameMap[0])
        feed.handleTap(at: CGPoint(x: top.midX, y: top.midY))
        XCTAssertEqual(rowTaps, [0])
        XCTAssertEqual(nodeTaps, 0)
    }

    func testSurfaceTapRecognizerDoesNotInterfereWithPan() {
        let surface = ShelfScrollSurface()
        let tap = surface.tapRecognizer
        XCTAssertNotNil(tap)
        XCTAssertEqual(tap?.cancelsTouchesInView, false)
        XCTAssertEqual(tap?.delaysTouchesBegan, false)
        XCTAssertEqual(tap?.delaysTouchesEnded, false)
        XCTAssertTrue(surface.panGestureRecognizer.isEnabled)
        surface.onTap = { _ in }
        surface.reset()
        XCTAssertNil(surface.onTap, "a pooled surface carries no tap target between shelves")
    }

    func testCardIndexBinarySearchHandlesGapsAndEnds() async throws {
        let feed = makeFeed(env: makeEnvironment())
        let c = try await unwrappedHost(feed).controller
        XCTAssertEqual(c.cardIndex(atContentX: 0), 0)
        XCTAssertEqual(c.cardIndex(atContentX: 119.9), 0)
        XCTAssertNil(c.cardIndex(atContentX: 124), "spacing gap")
        XCTAssertEqual(c.cardIndex(atContentX: 128), 1)
        XCTAssertNil(c.cardIndex(atContentX: -1))
        XCTAssertNil(c.cardIndex(atContentX: c.contentWidth + 1))
    }
}
#endif
