// FeedScrollViewShelfHostingTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

/// Shelves hosted in a real `FeedScrollView`: residency on the outer boundary event, surfaces on
/// the synchronous scroll path, cards mounted, offsets kept across outer recycle.
@MainActor
final class FeedScrollViewShelfHostingTests: XCTestCase {

    private struct Row: Identifiable, Sendable {
        let id: Int
        var isShelf: Bool { id % 4 == 3 }
    }

    private let poolCapacity = 3
    private let surfaceCapacity = 2

    private func makeEnvironment() -> RenderEnvironment {
        let dc = DimensionCache()
        let videoPrep = VideoPreparationActor()
        return RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(dimensionCache: dc), gifActor: GIFActor(),
            videoController: VideoController(videoPreparation: videoPrep),
            videoPreparation: videoPrep, bitmapCache: BitmapCache(),
            shelfPoolCapacity: poolCapacity, shelfSurfacePoolCapacity: surfaceCapacity)
    }

    private func makeFeed(env: RenderEnvironment, rows: Int = 40, withShelves: Bool = true) -> FeedScrollView<Row> {
        let feed = FeedScrollView<Row>(environment: env, frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        feed.cellBuilder = { row in
            if row.isShelf && withShelves {
                return VStackNode {
                    TextNode("Shelf \(row.id)")
                    ShelfNode(items: Array(0..<20), id: \.self) { card in
                        VStackNode { TextNode("Card \(card)") }
                    }.shelfHeight(160).cardWidth(120)
                }
            }
            return AsyncImageNode(url: nil, aspectRatio: 3.5)
        }
        feed.items = (0..<rows).map { Row(id: $0) }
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

    private func scroll(_ feed: FeedScrollView<Row>, to y: CGFloat) {
        feed.contentOffset = CGPoint(x: 0, y: y)
        feed.layoutSubviews()
    }

    private func onScreenHost(_ feed: FeedScrollView<Row>) -> ShelfHost? {
        let top = feed.contentOffset.y, bottom = top + feed.bounds.height
        return feed.shelves.hosts.values.first { $0.frame.maxY > top && $0.frame.minY < bottom }
    }

    private func assertBounds(_ env: RenderEnvironment, _ feed: FeedScrollView<Row>, _ ctx: String) {
        XCTAssertLessThanOrEqual(env.shelfPool.residentCount, poolCapacity, "residency bounded: \(ctx)")
        XCTAssertLessThanOrEqual(env.shelfSurfacePool.liveCount, surfaceCapacity, "surfaces bounded: \(ctx)")
        XCTAssertLessThanOrEqual(env.shelfSurfacePool.heldCount, surfaceCapacity, "held surfaces bounded: \(ctx)")
    }

    func testScrollingKeepsResidencyAndSurfacesBounded() async {
        let env = makeEnvironment()
        let feed = makeFeed(env: env)
        await settle(feed, "a shelf is hosted") { !feed.shelves.hosts.isEmpty }
        var y: CGFloat = 0
        while y < 4000 {
            y += 150
            scroll(feed, to: y)
            assertBounds(env, feed, "y=\(y)")
            await Task.yield()
        }
        assertBounds(env, feed, "end")
    }

    func testOffWindowShelvesHaveNoSlotAndNoHost() async {
        let env = makeEnvironment()
        let feed = makeFeed(env: env)
        await settle(feed, "a shelf is hosted") { !feed.shelves.hosts.isEmpty }
        let resident = env.shelfPool.residentKeys
        XCTAssertFalse(resident.isEmpty)
        for (key, host) in feed.shelves.hosts {
            XCTAssertTrue(resident.contains(key), "a host exists only for a resident shelf")
            XCTAssertTrue(host.frame.minY < 667 + 667, "hosted shelf is near the window")
        }
        let far = BlockKey(boxedItemID: AnyHashable(39), index: 1, blockID: nil)
        XCTAssertNil(env.shelfPool.slot(for: far), "off-window shelf has no ring and no pipeline")
    }

    func testOnScreenShelfMountsCardsWithContents() async {
        let env = makeEnvironment()
        let feed = makeFeed(env: env)
        scroll(feed, to: 250)
        await settle(feed, "an on-screen shelf shows cards with contents") {
            guard let host = onScreenHost(feed) else { return false }
            return host.controller.visibleCells.values.contains { cell in
                cell.sublayers.values.contains { $0.contents != nil }
            }
        }
        let host = onScreenHost(feed)
        XCTAssertNotNil(host?.controller.surface, "an on-screen shelf gets a surface")
        XCTAssertTrue(host?.controller.contentLayer.superlayer === host?.controller.surface?.layer)
    }

    func testHorizontalOffsetSurvivesScrollAwayAndBack() async throws {
        let env = makeEnvironment()
        let feed = makeFeed(env: env)
        scroll(feed, to: 250)
        await settle(feed, "an on-screen shelf has a surface") { onScreenHost(feed)?.controller.surface != nil }
        let host = try XCTUnwrap(onScreenHost(feed))
        let key = host.key
        let surface = try XCTUnwrap(host.controller.surface)
        surface.setOffsetX(200)
        XCTAssertEqual(host.controller.offsetX, 200, accuracy: 0.5)

        scroll(feed, to: 3000)
        await settle(feed, "the first shelf is torn down after scrolling away") { feed.shelves.hosts[key] == nil }
        XCTAssertEqual(env.shelfPool.savedOffsetX(for: key), 200, accuracy: 0.5, "offset recorded on recycle")

        scroll(feed, to: 250)
        await settle(feed, "the shelf returns with a surface") { feed.shelves.hosts[key]?.controller.surface != nil }
        XCTAssertEqual(feed.shelves.hosts[key]?.controller.surface?.contentOffset.x ?? -1, 200, accuracy: 0.5)
    }

    func testNoTaskSpawnPerFrameInSteadyState() async {
        let env = makeEnvironment()
        let feed = makeFeed(env: env)
        scroll(feed, to: 250)
        await settle(feed, "shelf cards mounted") {
            onScreenHost(feed)?.controller.visibleCells.isEmpty == false
        }
        for _ in 0..<5 { await Task.yield(); feed.layoutSubviews() }
        let outer = feed._taskSpawnCount
        let inner = feed.shelves.hosts.values.map { $0.controller.boundaryTaskSpawnCount }.reduce(0, +)
        for _ in 0..<100 { feed.layoutSubviews() }
        XCTAssertEqual(feed._taskSpawnCount, outer, "no outer Task spawn at a fixed offset")
        XCTAssertEqual(feed.shelves.hosts.values.map { $0.controller.boundaryTaskSpawnCount }.reduce(0, +), inner)
    }

    func testFeedWithoutShelvesStaysShelfFree() async {
        let env = makeEnvironment()
        let feed = makeFeed(env: env, withShelves: false)
        for y in stride(from: CGFloat(0), to: 2000, by: 200) { scroll(feed, to: y); await Task.yield() }
        XCTAssertTrue(feed.shelves.hosts.isEmpty)
        XCTAssertEqual(env.shelfPool.residentCount, 0)
        XCTAssertEqual(env.shelfSurfacePool.liveCount, 0)
        XCTAssertFalse(feed.subviews.contains { $0 is ShelfClipView || $0 is ShelfScrollSurface }, "no shelf views")
    }
}
#endif
