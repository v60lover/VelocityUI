// FeedScrollViewMediaVisibilityTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

/// Mount / bucket / unmount events from a real `FeedScrollView`, including shelf cards.
@MainActor
final class FeedScrollViewMediaVisibilityTests: XCTestCase {

    private struct Row: Identifiable, Sendable {
        let id: Int
    }

    private let videoURL = URL(string: "https://example.com/v.mp4")

    private func makeEnvironment(sink: RecordingMediaSink) -> RenderEnvironment {
        let dc = DimensionCache()
        let videoPrep = VideoPreparationActor()
        return RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(dimensionCache: dc), gifActor: GIFActor(),
            videoController: VideoController(videoPreparation: videoPrep),
            videoPreparation: videoPrep, bitmapCache: BitmapCache(),
            mediaVisibilitySink: sink, notificationCenter: NotificationCenter())
    }

    private func makeFeed(
        env: RenderEnvironment, rows: Int = 40, builder: @escaping @MainActor (Row) -> any RenderNode
    ) -> FeedScrollView<Row> {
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

    func testMediaFreeFeedEmitsNoEvents() async {
        let sink = RecordingMediaSink()
        let feed = makeFeed(env: makeEnvironment(sink: sink)) { _ in AsyncImageNode(url: nil, aspectRatio: 3.5) }
        await settle(feed, "rows resolve") { feed.workingRange.entry(at: 0) != nil }
        var y: CGFloat = 0
        while y < 3000 { y += 120; scroll(feed, to: y) }
        XCTAssertTrue(sink.events.isEmpty, "no media fragment, no sink traffic")
        XCTAssertTrue(feed.mediaTracker.isEmpty)
    }

    func testVideoRowMountsThenBucketsDownThenUnmounts() async throws {
        let sink = RecordingMediaSink()
        let feed = makeFeed(env: makeEnvironment(sink: sink)) { [videoURL] row -> any RenderNode in
            if row.id == 2 { return AsyncVideoNode(url: videoURL, aspectRatio: 1.5) }
            return AsyncImageNode(url: nil, aspectRatio: 3.5)
        }
        await settle(feed, "video mounts") { !sink.events.isEmpty }
        guard case .mount(let key, .video)? = sink.events.first else { return XCTFail("first event is a video mount") }
        await settle(feed, "video fully visible") { sink.buckets(for: key).last == 10 }

        let frame = feed.resolvedFrames[2]
        var y: CGFloat = 0
        while y < frame.maxY + 20 { y += 15; scroll(feed, to: y) }
        XCTAssertEqual(sink.buckets(for: key), Array((0...10).reversed()), "every 0.1 bucket once, in order")

        scroll(feed, to: feed.contentSize.height - feed.bounds.height)
        await settle(feed, "video unmounts after recycle") { sink.events(for: key).last == .unmount(key) }
        let mounts = sink.events(for: key).filter { if case .mount = $0 { return true } else { return false } }
        XCTAssertEqual(mounts.count, 1)
    }

    func testSteadyStatePassesEmitNothing() async {
        let sink = RecordingMediaSink()
        let feed = makeFeed(env: makeEnvironment(sink: sink)) { [videoURL] row -> any RenderNode in
            if row.id == 1 { return AsyncVideoNode(url: videoURL, aspectRatio: 1.5) }
            return AsyncImageNode(url: nil, aspectRatio: 3.5)
        }
        await settle(feed, "video reaches full bucket") {
            sink.events.contains { if case .bucket(_, 10) = $0 { return true } else { return false } }
        }
        let before = sink.events.count
        for _ in 0..<50 { feed.layoutSubviews() }
        XCTAssertEqual(sink.events.count, before)
    }

    func testShelfCardFractionClipsToShelfViewport() async {
        let sink = RecordingMediaSink()
        let feed = makeFeed(env: makeEnvironment(sink: sink), rows: 3) { [videoURL] row -> any RenderNode in
            if row.id == 0 {
                return ShelfNode(items: Array(0..<3), id: \.self) { _ in
                    VStackNode { AsyncVideoNode(url: videoURL, aspectRatio: 1) }
                }.shelfHeight(150).cardWidth(150)
            }
            return AsyncImageNode(url: nil, aspectRatio: 3.5)
        }
        await settle(feed, "three shelf videos mount") {
            sink.events.filter { if case .mount = $0 { return true } else { return false } }.count == 3
        }
        await settle(feed, "every card reported a bucket") {
            sink.events.filter { if case .bucket = $0 { return true } else { return false } }.count == 3
        }
        var lastBuckets: [Int] = []
        for event in sink.events { if case .bucket(_, let b) = event { lastBuckets.append(b) } }
        // Cards sit at x = 0, 158, 316 in a 375pt shelf: the third shows 59 of 150pt (0.39).
        XCTAssertEqual(lastBuckets.sorted(), [3, 10, 10])
    }
}
#endif
