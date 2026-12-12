// VideoFeedWiringTests.swift

#if canImport(UIKit)
import AVFoundation
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

/// Register/unregister pairing from a real `FeedScrollView`, for feed rows and shelf cards.
@MainActor
final class VideoFeedWiringTests: XCTestCase {
    private struct Row: Identifiable, Sendable { let id: Int }

    private var fixture: URL!

    override func setUp() async throws {
        fixture = try await VideoSpikeSupport.makeFixture(name: "feed", frames: 60)
    }

    private func makeController() -> VideoController {
        VideoController(
            videoPreparation: VideoPreparationActor(), maxAttached: 3, audioPolicy: .leaveAlone,
            notificationCenter: NotificationCenter(), configuration: .init(),
            signals: VideoPlaybackSignals { true }, scheduling: .manual, now: { 1000 },
            audioConfigurator: RecordingAudioConfigurator())
    }

    private func makeFeed(
        controller: VideoController, rows: Int = 40, builder: @escaping @MainActor (Row) -> any RenderNode
    ) -> FeedScrollView<Row> {
        let dc = DimensionCache()
        let prep = controller.videoPreparation
        let env = RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(dimensionCache: dc), gifActor: GIFActor(),
            videoController: controller, videoPreparation: prep, bitmapCache: BitmapCache(),
            mediaVisibilitySink: controller, notificationCenter: NotificationCenter())
        let feed = FeedScrollView<Row>(
            environment: env, frame: CGRect(x: 0, y: 0, width: 375, height: 667),
            notificationCenter: NotificationCenter())
        feed.cellBuilder = builder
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

    /// Keys the visibility tracker reports for video rows whose cell is mounted.
    private func mountedVideoKeys(_ feed: FeedScrollView<Row>) -> Set<BlockKey> {
        Set(feed.mediaRefs.filter { $0.kind == .video && feed.visibleCells[$0.itemIndex] != nil }.map(\.key))
    }

    func testFeedRowsRegisterOnMountWithTrackerKeysAndUnregisterOnRecycle() async {
        let controller = makeController()
        let url = fixture!
        let feed = makeFeed(controller: controller) { row -> any RenderNode in
            if row.id % 4 == 1 { return AsyncVideoNode(url: url, aspectRatio: 16.0 / 9, cornerRadius: 12) }
            return AsyncImageNode(url: nil, aspectRatio: 3.5)
        }
        await settle(feed, "visible video rows register") {
            let mounted = mountedVideoKeys(feed)
            return !mounted.isEmpty && controller._registeredKeys == mounted
        }
        let first = controller._registeredKeys
        XCTAssertEqual(first, mountedVideoKeys(feed), "same keys the tracker reports under")

        scroll(feed, to: feed.contentSize.height - feed.bounds.height)
        await settle(feed, "old rows unregister after recycle") { first.isDisjoint(with: controller._registeredKeys) }
        XCTAssertEqual(controller._registeredKeys, mountedVideoKeys(feed))
        for key in first { XCTAssertFalse(controller._isAttached(key)) }

        feed.items = []
        feed.layoutSubviews()
        XCTAssertTrue(controller._registeredKeys.isEmpty)
        XCTAssertFalse(controller._hasEntries, "tracker unmount forgets every key")
    }

    func testScrollInducedRecycleOfTheSameItemRegistersAgainAndPaintsPosterFromCache() async {
        let controller = makeController()
        let url = fixture!
        let feed = makeFeed(controller: controller) { row -> any RenderNode in
            if row.id == 1 { return AsyncVideoNode(url: url, aspectRatio: 16.0 / 9, cornerRadius: 12) }
            return AsyncImageNode(url: nil, aspectRatio: 3.5)
        }
        await settle(feed, "row 1 registers and gets a generated poster") {
            feed.visibleCells[1]?.videoHosts.values.first?.hasPoster == true && !controller._registeredKeys.isEmpty
        }
        scroll(feed, to: feed.contentSize.height - feed.bounds.height)
        await settle(feed, "row 1 unregisters") { controller._registeredKeys.isEmpty }
        scroll(feed, to: 0)
        // The poster comes from the generated-poster cache in the same pass, so no gray gap.
        let host = feed.visibleCells[1]?.videoHosts.values.first
        XCTAssertEqual(host?.hasPoster, true, "poster is painted synchronously on remount")
        await settle(feed, "registers again") { !controller._registeredKeys.isEmpty }
    }

    func testShelfCardsRegisterAndUnregisterOnResidencyRelease() async {
        let controller = makeController()
        let url = fixture!
        let feed = makeFeed(controller: controller, rows: 40) { row -> any RenderNode in
            if row.id == 0 {
                return ShelfNode(items: Array(0..<3), id: \.self) { _ in
                    VStackNode { AsyncVideoNode(url: url, aspectRatio: 1) }
                }.shelfHeight(150).cardWidth(150)
            }
            return AsyncImageNode(url: nil, aspectRatio: 3.5)
        }
        await settle(feed, "three shelf cards register") { controller._registeredKeys.count == 3 }
        let keys = controller._registeredKeys
        XCTAssertTrue(keys.allSatisfy { $0.itemID != AnyHashable("x") })

        scroll(feed, to: feed.contentSize.height - feed.bounds.height)
        await settle(feed, "shelf release unregisters every card") { controller._registeredKeys.isEmpty }
        XCTAssertTrue(keys.allSatisfy { !controller._isAttached($0) })
        XCTAssertFalse(controller._hasEntries)
    }

    func testShelfDragSignalPairsAndTeardownReleasesIt() async {
        let env = RenderEnvironment()
        let key = BlockKey(itemID: "feed", blockID: BlockID("shelf-drag"))
        let slot = env.shelfPool.acquire(for: key)!
        let url = fixture!
        let tables = (0..<3).map { card in
            flatten(VStackNode { AsyncVideoNode(url: url, aspectRatio: 1) },
                    itemID: ShelfCardID(shelf: key, card: card))
        }
        let controller = ShelfController(
            slot: slot, tables: tables,
            configuration: .init(cardWidth: 140, height: 180, spacing: 8),
            viewportWidth: 320, displayScale: 2, environment: env)
        let surface = ShelfScrollSurface()
        controller.attach(surface: surface)

        surface.scrollViewWillBeginDragging(surface)
        XCTAssertTrue(env.videoController.isInteractionActive)
        surface.scrollViewDidEndDragging(surface, willDecelerate: true)
        XCTAssertTrue(env.videoController.isInteractionActive, "deceleration still counts as dragging")
        surface.scrollViewDidEndDecelerating(surface)
        XCTAssertFalse(env.videoController.isInteractionActive)

        surface.scrollViewWillBeginDragging(surface)
        controller.teardown()
        XCTAssertFalse(env.videoController.isInteractionActive, "teardown mid-drag releases the signal")
    }
}
#endif
