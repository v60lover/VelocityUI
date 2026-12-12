// WarmUpTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
import os
@_spi(Diagnostics) @testable import VelocityUI

// MARK: - URLProtocol helper

/// Serves a 2×2 JPEG synchronously. Counts requests per URL so tests can verify
/// that warmUp makes exactly one network fetch per image fragment, and that a second
/// warmUp call for the same items makes zero additional fetches (idempotency).
private final class WarmUpCountingProtocol: URLProtocol {
    nonisolated(unsafe) private static let _lock = OSAllocatedUnfairLock(
        initialState: [URL: Int]()
    )

    static func count(for url: URL) -> Int { _lock.withLock { $0[url, default: 0] } }
    static func reset() { _lock.withLock { $0.removeAll() } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }

    override func startLoading() {
        if let url = request.url {
            WarmUpCountingProtocol._lock.withLock { $0[url, default: 0] += 1 }
        }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let data = UIGraphicsImageRenderer(
            size: CGSize(width: 2, height: 2),
            format: fmt
        ).jpegData(withCompressionQuality: 0.9) { ctx in
            UIColor.systemGreen.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        let resp = URLResponse(
            url: request.url!,
            mimeType: "image/jpeg",
            expectedContentLength: data.count,
            textEncodingName: nil
        )
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - Test types

private struct TestItem: Identifiable, Sendable, Equatable {
    let id: Int
    let imageURL: URL
}

private struct TestCell: RenderView {
    let item: TestItem
    var renderBody: AsyncImageNode {
        AsyncImageNode(url: item.imageURL, aspectRatio: 1.5)
    }
}

// MARK: - Tests

private struct MediaItem: Identifiable, Sendable, Equatable {
    let id: Int
    let imageURL: URL
    let gifURL: URL
    let videoURL: URL
}

private struct MediaCell: RenderView {
    let item: MediaItem
    var renderBody: VStackNode {
        VStackNode(spacing: 4) {
            AsyncImageNode(url: item.imageURL, aspectRatio: 1.5)
            AsyncGIFNode(url: item.gifURL, aspectRatio: 1)
            AsyncVideoNode(url: item.videoURL, aspectRatio: 1)
        }
    }
}

@MainActor
final class WarmUpTests: XCTestCase {
    private var files: [URL] = []

    /// One-time settle window after the whole class finishes — warmUp() spawns real concurrent
    /// prefetch Tasks against a real ImageActor. See VelocityUI-1su.6.
    nonisolated override class func tearDown() {
        Thread.sleep(forTimeInterval: 1.0)
        super.tearDown()
    }

    override func tearDown() async throws {
        for url in files { try? FileManager.default.removeItem(at: url) }
        files.removeAll()
        try await super.tearDown()
    }

    private func makeSession() -> URLSession {
        WarmUpCountingProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [WarmUpCountingProtocol.self]
        return URLSession(configuration: config)
    }

    private func items(_ n: Int, host: String) -> [TestItem] {
        (0..<n).map { TestItem(id: $0, imageURL: URL(string: "https://\(host).example/\($0).jpg")!) }
    }

    private func feed(_ items: [TestItem], _ env: RenderEnvironment, layout: GridLayout = .vertical())
        -> AsyncFeed<TestItem, TestCell> {
        AsyncFeed(items: items, environment: env, layout: layout) { TestCell(item: $0) }
    }

    private func warm<C>(_ feed: AsyncFeed<TestItem, C>, width: CGFloat, scale: CGFloat = 2) async {
        await feed.warmUp(first: 100, containerWidth: width, scale: scale, category: .unspecified).value
    }

    /// Mounts `feed` at `width` like SwiftUI would and runs the first layout pass.
    private func mount<I, C>(_ feed: AsyncFeed<I, C>, width: CGFloat) -> FeedScrollView<I> {
        let coordinator = feed.makeCoordinator()
        let view = feed._testMakeUIView(coordinator: coordinator)
        view.frame = CGRect(x: 0, y: 0, width: width, height: 2000)
        feed._testUpdateUIView(uiView: view, coordinator: coordinator)
        view.layoutSubviews()
        return view
    }

    private func mountScale<I>(_ view: FeedScrollView<I>) -> CGFloat { max(1, view.traitCollection.displayScale) }

    // MARK: - Caches

    /// After awaiting warmUp, LayoutCache holds an entry per item and every image is resident in
    /// the NSCache that mount reads synchronously, fetched exactly once.
    func testWarmUp_populatesBothCaches() async {
        let env = RenderEnvironment(session: makeSession())
        let items = items(3, host: "warmup-caches")
        await warm(feed(items, env), width: 375)

        for item in items {
            let table = flatten(TestCell(item: item).renderBody, itemID: item.id)
            let entry = await env.layoutCache.get(CacheKey(layoutHash: table.layoutHash, width: 375))
            XCTAssertNotNil(entry, "LayoutCache must have a CellEntry for item \(item.id) after warmUp")
            // AsyncImageNode(aspectRatio: 1.5) at width 375 -> (375, 250).
            XCTAssertNotNil(env.imageActor.cachedImage(
                for: item.imageURL, targetSize: CGSize(width: 375, height: 250), cornerRadius: 0, scale: 2),
                "image \(item.id) must be cached after warmUp")
            XCTAssertEqual(WarmUpCountingProtocol.count(for: item.imageURL), 1, "exactly one fetch per image")
        }
    }

    /// `.contentPadding` is subtracted by warmUp itself: no width math at the call site.
    func testWarmUp_contentPadding_warmsAtThePaddedWidth() async {
        let env = RenderEnvironment(session: makeSession())
        let items = items(2, host: "warmup-padding")
        await warm(feed(items, env).contentPadding(.horizontal, 16), width: 375)

        let hash = flatten(TestCell(item: items[0]).renderBody, itemID: items[0].id).layoutHash
        let padded = await env.layoutCache.get(CacheKey(layoutHash: hash, width: 343))
        XCTAssertNotNil(padded, "warmed at 375 - 16 - 16")
        let full = await env.layoutCache.get(CacheKey(layoutHash: hash, width: 375))
        XCTAssertNil(full, "must not warm at the raw container width")
    }

    /// A tile covering two columns is warmed at the full span width; a one-column tile at the column width.
    func testWarmUp_spanGrid_cachesWideTileAtSpanWidth() async {
        let env = RenderEnvironment(session: makeSession())
        let spacing: CGFloat = 8
        let items = items(2, host: "warmup-span")
        let grid = feed(items, env, layout: .grid(columns: 2, spacing: spacing))
            .gridSpan { $0.id == 0 ? GridSpan(columns: 5) : .one }
        await warm(grid, width: 375)

        let column = GridLayoutProvider.colWidth(availableWidth: 375, columns: 2, spacing: spacing)
        let full = MeasureWidths.spanWidth(columns: 2, columnWidth: column, spacing: spacing)
        let wide = flatten(TestCell(item: items[0]).renderBody, itemID: items[0].id).layoutHash
        let narrow = flatten(TestCell(item: items[1]).renderBody, itemID: items[1].id).layoutHash

        let wideEntry = await env.layoutCache.get(CacheKey(layoutHash: wide, width: full))
        XCTAssertEqual(wideEntry?.layout.totalFrame.width, full, "a 5-column span clamps to the 2-column grid")
        let wideAtColumn = await env.layoutCache.get(CacheKey(layoutHash: wide, width: column))
        XCTAssertNil(wideAtColumn, "the wide tile must not be warmed at the column width")
        let narrowEntry = await env.layoutCache.get(CacheKey(layoutHash: narrow, width: column))
        XCTAssertNotNil(narrowEntry, "a one-column tile is warmed at the column width")
    }

    /// `first:` bounds the head-set: items past it are not warmed.
    func testWarmUp_firstCount_boundsTheHeadSet() async {
        let env = RenderEnvironment(session: makeSession())
        let items = items(5, host: "warmup-head")
        await feed(items, env).warmUp(first: 2, containerWidth: 375, scale: 2, category: .unspecified).value
        XCTAssertEqual(env.warmUpStats.warmedItems, 2)
        XCTAssertEqual(WarmUpCountingProtocol.count(for: items[4].imageURL), 0, "item 4 is past the head-set")
    }

    func testWarmUp_emptyItems_completesImmediately() async {
        let env = RenderEnvironment(session: makeSession())
        await warm(feed([], env), width: 375)
        XCTAssertEqual(env.warmUpStats, WarmUpStats())
    }

    /// The second call for the same feed hits both caches: zero network requests.
    func testWarmUp_calledTwice_isIdempotent() async {
        let env = RenderEnvironment(session: makeSession())
        let items = items(2, host: "warmup-idempotent")
        let warmed = feed(items, env)
        await warm(warmed, width: 375)
        WarmUpCountingProtocol.reset()
        await warm(warmed, width: 375)
        for item in items {
            XCTAssertEqual(WarmUpCountingProtocol.count(for: item.imageURL), 0, "second warmUp must not refetch")
        }
        XCTAssertEqual(env.warmUpStats.warmedItems, 2, "an item still waiting to mount is counted once")
    }

    /// Cancelling the returned Task and awaiting it must complete without hanging.
    func testWarmUp_cancellation_doesNotDeadlock() async {
        let env = RenderEnvironment(session: makeSession())
        let task = feed(items(5, host: "warmup-cancel"), env)
            .warmUp(first: 5, containerWidth: 375, scale: 2, category: .unspecified)
        task.cancel()
        await task.value
    }

    // MARK: - Stats at mount

    /// A padded feed warmed with no width math mounts with every layout and image ready.
    func testWarmUp_paddedFeedMountsWithHits() async {
        let env = RenderEnvironment(session: makeSession())
        let items = items(3, host: "warmup-hits")
        let padded = feed(items, env).contentPadding(.horizontal, 16)
        let probe = mount(feed([], RenderEnvironment()), width: 375)
        await padded.warmUp(first: 3, containerWidth: 375, scale: mountScale(probe), category: .unspecified).value

        let view = mount(padded, width: 375)
        XCTAssertEqual(view.containerWidth, 343, "the mounted feed lays out between the side insets")
        XCTAssertEqual(view.contentInset.left, 16)
        XCTAssertEqual(env.warmUpStats.warmedItems, 3)
        XCTAssertEqual(env.warmUpStats.layoutHits, 3, "\(env.warmUpStats)")
        XCTAssertEqual(env.warmUpStats.layoutMisses, 0)
        XCTAssertEqual(env.warmUpStats.imageHits, 3, "\(env.warmUpStats)")
        XCTAssertEqual(env.warmUpStats.imageMisses, 0)
    }

    /// Warming at one width and mounting at another shows up as layout misses.
    func testWarmUp_widthMismatchIsCountedAsMisses() async {
        let env = RenderEnvironment(session: makeSession())
        let items = items(3, host: "warmup-miss")
        let warmed = feed(items, env)
        let probe = mount(feed([], RenderEnvironment()), width: 375)
        await warmed.warmUp(first: 3, containerWidth: 375, scale: mountScale(probe), category: .unspecified).value

        _ = mount(warmed, width: 320)
        XCTAssertEqual(env.warmUpStats.layoutHits, 0, "\(env.warmUpStats)")
        XCTAssertEqual(env.warmUpStats.layoutMisses, 3, "\(env.warmUpStats)")
    }

    // MARK: - GIF first frames and video posters

    /// warmUp decodes the GIF's first frame and the video's poster, and opens neither a GIF
    /// player nor an AVPlayer. At mount both are on screen in the first frame.
    func testWarmUp_gifFirstFrameAndVideoPosterAreReadyAtMount() async throws {
        let env = RenderEnvironment(session: makeSession())
        let gif = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        try SpikeGIF.build(width: 32, height: 32, frames: (0..<3).map { SpikeGIF.patternFrame(size: 32, index: $0) })
            .write(to: gif)
        files.append(gif)
        let video = try await VideoSpikeSupport.makeFixture(name: "warmup-\(UUID().uuidString)", frames: 6)
        files.append(video)
        let item = MediaItem(
            id: 0, imageURL: URL(string: "https://warmup-media.example/0.jpg")!, gifURL: gif, videoURL: video)
        let media = AsyncFeed(items: [item], environment: env) { MediaCell(item: $0) }
        let probe = mount(feed([], RenderEnvironment()), width: 300)
        let scale = mountScale(probe)

        await media.warmUp(first: 1, containerWidth: 300, scale: scale, category: .unspecified).value

        let side = CGSize(width: 300, height: 300)
        XCTAssertNotNil(env.gifActor.cachedFirstFrame(for: gif, targetSize: side, scale: scale), "GIF frame 0 warmed")
        XCTAssertNotNil(env.videoPreparation.cachedPoster(
            for: video, targetSize: side, scale: scale, contentMode: .fit), "video poster warmed")
        XCTAssertTrue(env.videoController.slots.isEmpty, "warmUp must not create an AVPlayer")
        let gifPlayers = await env.gifActor.stats().playerCount
        XCTAssertEqual(gifPlayers, 0, "warmUp must not open a GIF player")

        _ = mount(media, width: 300)
        XCTAssertEqual(env.warmUpStats.imageHits, 3, "image, GIF frame and poster ready: \(env.warmUpStats)")
        XCTAssertEqual(env.warmUpStats.imageMisses, 0)
    }
}
#endif
