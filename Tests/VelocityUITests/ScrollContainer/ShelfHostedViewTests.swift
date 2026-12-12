// ShelfHostedViewTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

private struct CardMap: HostedViewContent {
    let card: Int
    @MainActor func makeView() -> UIView {
        let v = UIView()
        v.accessibilityIdentifier = "card-\(card)"
        return v
    }
}

/// `HostingNode` inside shelf cards: views live on the shelf surface, share the feed's budget,
/// and fall back to placeholders when the shelf loses its surface or leaves the screen.
@MainActor
final class ShelfHostedViewTests: XCTestCase {
    private struct Row: Identifiable, Sendable { let id: Int }

    private func make(capacity: Int = 3) -> (FeedScrollView<Row>, HostedViewStore) {
        let dc = DimensionCache()
        let videoPrep = VideoPreparationActor()
        let store = HostedViewStore(capacity: capacity, parkingCapacity: 8, notificationCenter: NotificationCenter(), usesDisplayLink: false)
        let env = RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(dimensionCache: dc), gifActor: GIFActor(),
            videoController: VideoController(videoPreparation: videoPrep),
            videoPreparation: videoPrep, bitmapCache: BitmapCache(), hostedViews: store)
        let feed = FeedScrollView<Row>(environment: env, frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        feed.cellBuilder = { row in
            if row.id == 0 {
                return VStackNode(spacing: 0) {
                    TextNode("Shelf")
                    ShelfNode(items: Array(0..<10), id: \.self) { card in
                        VStackNode(spacing: 0) {
                            TextNode("Card \(card)")
                            HostingNode(CardMap(card: card), height: 100)
                        }
                    }.shelfHeight(160).cardWidth(150)
                }
            }
            return AsyncImageNode(url: nil, aspectRatio: 1)
        }
        feed.items = (0..<20).map { Row(id: $0) }
        return (feed, store)
    }

    private func settle(_ feed: FeedScrollView<Row>, _ store: HostedViewStore, _ message: String,
                        until condition: () -> Bool) async {
        var spins = 0
        while !condition() && spins < 100_000 {
            feed.layoutSubviews()
            for host in feed.shelves.hosts.values { host.controller.refresh() }
            store.commit()
            await Task.yield()
            spins += 1
        }
        XCTAssertTrue(condition(), message)
    }

    private func controller(_ feed: FeedScrollView<Row>) -> ShelfController? {
        feed.shelves.hosts.values.first?.controller
    }

    /// Card ids are wrapped with their shelf's key, so tests find card views by their content.
    private func cardView(_ feed: FeedScrollView<Row>, _ card: Int) -> UIView? {
        controller(feed)?.hostedViews.placedViews.values.first { $0.accessibilityIdentifier == "card-\(card)" }
    }

    func testCardViewsMountOnTheShelfSurfaceAndScrollWithIt() async throws {
        let (feed, store) = make()
        await settle(feed, store, "card 0's view mounts") {
            cardView(feed, 0) != nil
        }
        let shelf = try XCTUnwrap(controller(feed))
        let surface = try XCTUnwrap(shelf.surface)
        let view = try XCTUnwrap(cardView(feed, 0))
        XCTAssertTrue(view.superview === surface, "in the surface, so it scrolls and clips with the cards")
        XCTAssertEqual(view.accessibilityIdentifier, "card-0")
        XCTAssertEqual(view.frame.width, 150)
        XCTAssertEqual(view.frame.height, 100)
        XCTAssertEqual(view.frame.minX, shelf.frames[0].minX, accuracy: 0.5)
        XCTAssertLessThanOrEqual(store.attachedCount, 3, "shelves draw from the shared budget")
    }

    func testLosingTheSurfaceParksViewsAndShowsPlaceholders() async throws {
        let (feed, store) = make()
        await settle(feed, store, "card 0's view mounts") {
            cardView(feed, 0) != nil
        }
        let shelf = try XCTUnwrap(controller(feed))
        let view = try XCTUnwrap(cardView(feed, 0))
        shelf.detachSurface()
        XCTAssertNil(view.superview, "no surface: the view is parked")
        XCTAssertFalse(shelf.hostedViews.placeholderFrames.isEmpty, "its slots show placeholders")
        XCTAssertTrue(shelf.hostedViews.placedViews.isEmpty)
    }

    func testScrollingTheFeedPastTheShelfReleasesItsViews() async throws {
        let (feed, store) = make()
        await settle(feed, store, "card 0's view mounts") {
            cardView(feed, 0) != nil
        }
        let view = try XCTUnwrap(cardView(feed, 0))
        let shelfBottom = try XCTUnwrap(feed.shelves.hosts.values.first?.frame.maxY)
        feed.contentOffset = CGPoint(x: 0, y: shelfBottom + 20)
        feed.layoutSubviews()
        XCTAssertNotNil(controller(feed), "the shelf itself is still hosted just above the screen")
        XCTAssertNil(view.superview, "off screen: parked, freeing budget for the feed")
    }

    func testGesturesSeeCardViews() async throws {
        let (feed, store) = make()
        await settle(feed, store, "card 0's view mounts") {
            cardView(feed, 0) != nil
        }
        let shelf = try XCTUnwrap(controller(feed))
        let surface = try XCTUnwrap(shelf.surface)
        let view = try XCTUnwrap(cardView(feed, 0))
        let center = surface.convert(CGPoint(x: view.frame.midX, y: view.frame.midY), to: feed)
        let hit = try XCTUnwrap(feed.hostedViewHit(at: center), "long press and feed pan see the card view")
        XCTAssertTrue(hit.view === view)
        XCTAssertEqual(hit.verticalScroll, .feed)

        let innerPan = UIPanGestureRecognizer()
        view.addGestureRecognizer(innerPan)
        XCTAssertTrue(feed.feedPanMustWait(for: innerPan), "the feed pan goes first")
        XCTAssertTrue(surface.gestureRecognizer(surface.panGestureRecognizer, shouldBeRequiredToFailBy: innerPan),
                      "the shelf pan goes first")
    }
}
#endif
