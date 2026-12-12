// HostedViewIntegrationTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

private struct TaggedMap: HostedViewContent {
    let post: Int
    @MainActor func makeView() -> UIView {
        let v = UIView()
        v.accessibilityIdentifier = "post-\(post)"
        return v
    }
}

/// End-to-end HostingNode behaviour in a real FeedScrollView (kuhp.7 groups 1-6).
@MainActor
final class HostedViewIntegrationTests: XCTestCase {
    private struct Row: Identifiable, Sendable { let id: Int }

    private func make(rows: [Int], capacity: Int = 3) -> (FeedScrollView<Row>, HostedViewStore) {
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
            VStackNode(spacing: 0) {
                TextNode("Above \(row.id)")
                HostingNode(TaggedMap(post: row.id), height: 200)
                TextNode("Below \(row.id)")
            }
        }
        feed.items = rows.map { Row(id: $0) }
        return (feed, store)
    }

    private func settle(_ feed: FeedScrollView<Row>, _ store: HostedViewStore, _ message: String,
                        until condition: () -> Bool) async {
        var spins = 0
        while !condition() && spins < 100_000 {
            feed.layoutSubviews()
            store.commit()
            await Task.yield()
            spins += 1
        }
        XCTAssertTrue(condition(), message)
    }

    private func view(_ feed: FeedScrollView<Row>, post: Int) -> UIView? {
        feed.hostedViews.placedViews.values.first { $0.accessibilityIdentifier == "post-\(post)" }
    }

    private func index(_ feed: FeedScrollView<Row>, of post: Int) -> Int? {
        feed.items.firstIndex { $0.id == post }
    }

    /// The view sits between the two text lines of its own cell.
    private func assertOnItsCell(_ feed: FeedScrollView<Row>, post: Int, _ ctx: String,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        let v = try XCTUnwrap(view(feed, post: post), "\(ctx): view placed", file: file, line: line)
        let cell = try XCTUnwrap(index(feed, of: post).map { feed.resolvedFrames[$0] }, file: file, line: line)
        XCTAssertGreaterThan(v.frame.minY, cell.minY, "\(ctx): below the first text", file: file, line: line)
        XCTAssertLessThan(v.frame.maxY, cell.maxY, "\(ctx): above the last text", file: file, line: line)
        XCTAssertEqual(v.frame.height, 200, "\(ctx): declared height", file: file, line: line)
    }

    func testViewFollowsItsCellWhenRowsAreInsertedAbove() async throws {
        let (feed, store) = make(rows: Array(10..<30))
        await settle(feed, store, "post 10 mounts") { view(feed, post: 10) != nil }
        try assertOnItsCell(feed, post: 10, "before insert")
        let before = try XCTUnwrap(view(feed, post: 10))
        feed.contentOffset = CGPoint(x: 0, y: 1)
        feed.layoutSubviews()
        feed.items = (0..<30).map { Row(id: $0) }
        feed.layoutSubviews()
        await settle(feed, store, "post 10 still placed") { view(feed, post: 10) != nil }
        try assertOnItsCell(feed, post: 10, "after insert above")
        XCTAssertTrue(view(feed, post: 10) === before, "same view instance")
    }

    func testContentPaddingNarrowsTheSlot() async throws {
        let (feed, store) = make(rows: Array(0..<10))
        feed.contentPadding = FeedContentPadding(leading: 16, trailing: 16)
        await settle(feed, store, "post 0 mounts") { view(feed, post: 0)?.frame.width == 343 }
        XCTAssertEqual(view(feed, post: 0)?.frame.minX, 0, "content coords; the inset shifts it on screen")
    }

    func testTouchesOnTheViewNeverReachTheFeedOverlay() async throws {
        let (feed, store) = make(rows: Array(0..<10))
        await settle(feed, store, "post 0 mounts") { view(feed, post: 0) != nil }
        let v = try XCTUnwrap(view(feed, post: 0))
        let inside = feed.hitTest(CGPoint(x: v.frame.midX, y: v.frame.midY), with: nil)
        XCTAssertTrue(inside === v, "the hosted view is hit, not the tap overlay")
        let beside = feed.hitTest(CGPoint(x: 20, y: feed.resolvedFrames[0].minY + 5), with: nil)
        XCTAssertTrue(beside === feed.interactionOverlay, "text above it still reaches the feed")
    }

    func testFlickingNeverShowsAnotherPostsView() async throws {
        let (feed, store) = make(rows: Array(0..<80))
        await settle(feed, store, "post 0 mounts") { view(feed, post: 0) != nil }
        let steps: [CGFloat] = [700, 1900, 3300, 5000, 3600, 1200, 300, 0]
        for y in steps {
            feed.contentOffset = CGPoint(x: 0, y: y)
            feed.layoutSubviews()
            store.commit()
            feed.layoutSubviews()
            for (key, v) in feed.hostedViews.placedViews {
                XCTAssertEqual(v.accessibilityIdentifier, "post-\(key.itemID)", "at y=\(y)")
                let i = try XCTUnwrap(feed.items.firstIndex { AnyHashable($0.id) == key.itemID })
                XCTAssertTrue(feed.resolvedFrames[i].contains(CGPoint(x: v.frame.midX, y: v.frame.midY)),
                              "view of post \(key.itemID) sits on its own cell at y=\(y)")
            }
        }
    }

    func testTextAroundTheViewPaints() async throws {
        let (feed, store) = make(rows: Array(0..<5))
        await settle(feed, store, "both text blocks of post 0 paint") {
            guard let cell = feed.visibleCells[0] else { return false }
            return cell.sublayers.values.filter { $0.contents != nil }.count >= 2
        }
    }
}
#endif
