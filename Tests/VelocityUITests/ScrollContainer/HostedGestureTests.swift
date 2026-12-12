// HostedGestureTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

private struct Panel: HostedViewContent {
    let post: Int
    @MainActor func makeView() -> UIView {
        let v = UIView()
        let inner = UIView()
        inner.frame = CGRect(x: 0, y: 0, width: 50, height: 50)
        v.addSubview(inner)
        return v
    }
}

@MainActor
final class HostedGestureTests: XCTestCase {
    private typealias Feed = FeedScrollView<Row>
    private struct Row: Identifiable, Sendable { let id: Int }

    private func owner(_ policy: HostedVerticalScroll, _ t: CGPoint, touches: Int = 1,
                       inner: (Bool, Bool)? = nil, height: CGFloat = 200) -> HostedDragOwner {
        Feed.hostedDragOwner(policy: policy, translation: t, touches: touches,
                             inner: inner.map { (canScrollTowardTop: $0.0, canScrollTowardBottom: $0.1) },
                             slotHeight: height, viewportHeight: 667)
    }

    func testDragPolicy() {
        XCTAssertEqual(owner(.feed, CGPoint(x: 2, y: 30)), .feed, "vertical drag scrolls the feed")
        XCTAssertEqual(owner(.feed, CGPoint(x: 30, y: 4)), .hosted, "horizontal drag pans the view")
        XCTAssertEqual(owner(.feed, CGPoint(x: 0, y: 30), touches: 2), .hosted, "two fingers go to the view")
        XCTAssertEqual(owner(.inner, CGPoint(x: 0, y: -30), inner: (false, true)), .hosted, "inner scroller can go down")
        XCTAssertEqual(owner(.inner, CGPoint(x: 0, y: -30), inner: (true, false)), .feed, "inner at its bottom: feed")
        XCTAssertEqual(owner(.inner, CGPoint(x: 0, y: 30), inner: (false, true)), .feed, "inner at its top: feed")
        XCTAssertEqual(owner(.inner, CGPoint(x: 0, y: 30), inner: (true, true)), .hosted)
        XCTAssertEqual(owner(.inner, CGPoint(x: 0, y: 30), inner: nil), .feed, "no inner scroll view: feed")
        XCTAssertEqual(owner(.inner, CGPoint(x: 0, y: 30), inner: (true, true), height: 900), .feed,
                       "taller than the feed: clamped to feed")
    }

    func testInnerScrollStateReadsTheFirstScrollView() {
        let host = UIView()
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        scroll.contentSize = CGSize(width: 100, height: 400)
        host.addSubview(scroll)
        var state = Feed.innerScrollState(in: host)
        XCTAssertEqual(state?.canScrollTowardTop, false)
        XCTAssertEqual(state?.canScrollTowardBottom, true)
        scroll.contentOffset = CGPoint(x: 0, y: 300)
        state = Feed.innerScrollState(in: host)
        XCTAssertEqual(state?.canScrollTowardTop, true)
        XCTAssertEqual(state?.canScrollTowardBottom, false)
        XCTAssertNil(Feed.innerScrollState(in: UIView()))
    }

    func testFeedPanWaitsOnlyForPansInsideHostedViews() async throws {
        let dc = DimensionCache()
        let videoPrep = VideoPreparationActor()
        let store = HostedViewStore(capacity: 3, parkingCapacity: 8, notificationCenter: NotificationCenter(), usesDisplayLink: false)
        let env = RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(dimensionCache: dc), gifActor: GIFActor(),
            videoController: VideoController(videoPreparation: videoPrep),
            videoPreparation: videoPrep, bitmapCache: BitmapCache(), hostedViews: store)
        let feed = Feed(environment: env, frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        feed.cellBuilder = { row in
            VStackNode(spacing: 0) {
                TextNode("Post \(row.id)")
                HostingNode(Panel(post: row.id), height: 200)
            }
        }
        feed.items = (0..<5).map { Row(id: $0) }
        let key = BlockKey(itemID: 0, index: 1)
        var spins = 0
        while feed.hostedViews.placedViews[key] == nil && spins < 100_000 {
            feed.layoutSubviews(); store.commit(); await Task.yield(); spins += 1
        }
        let view = try XCTUnwrap(feed.hostedViews.placedViews[key])

        let innerPan = UIPanGestureRecognizer()
        view.subviews[0].addGestureRecognizer(innerPan)
        XCTAssertTrue(feed.feedPanMustWait(for: innerPan), "a pan inside the hosted view waits for the feed")
        let outsidePan = UIPanGestureRecognizer()
        feed.interactionOverlay.addGestureRecognizer(outsidePan)
        XCTAssertFalse(feed.feedPanMustWait(for: outsidePan))
        let innerTap = UITapGestureRecognizer()
        view.addGestureRecognizer(innerTap)
        XCTAssertFalse(feed.feedPanMustWait(for: innerTap), "taps are never delayed")

        XCTAssertNotNil(feed.hostedViews.hostedView(at: CGPoint(x: view.frame.midX, y: view.frame.midY)),
                        "long press and pan see the hosted view under the finger")
        XCTAssertNil(feed.hostedViews.hostedView(at: CGPoint(x: 10, y: view.frame.minY - 5)), "just above it: the feed")
    }
}
#endif
