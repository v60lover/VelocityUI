// ShelfEntryWarmTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

private final class WarmInstantImageProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }

    override func startLoading() {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2), format: fmt)
            .jpegData(withCompressionQuality: 0.9) { ctx in
                UIColor.systemBlue.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
            }
        let resp = URLResponse(
            url: request.url!, mimeType: "image/jpeg", expectedContentLength: data.count, textEncodingName: nil)
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// A shelf entering the outer residency window warms its first screen of cards before any host
/// exists: the visible cards at the saved offset plus the `warmBehind` / `warmAhead` margin.
@MainActor
final class ShelfEntryWarmTests: XCTestCase {

    private let cardCount = 30
    private let feedWidth: CGFloat = 375

    private func url(_ card: Int) -> URL { URL(string: "https://warm.example.com/\(card).jpg")! }

    private func makeEnvironment() -> RenderEnvironment {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [WarmInstantImageProtocol.self]
        let session = URLSession(configuration: cfg)
        let dc = DimensionCache(session: session)
        let videoPrep = VideoPreparationActor()
        return RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(session: session, dimensionCache: dc), gifActor: GIFActor(),
            videoController: VideoController(videoPreparation: videoPrep),
            videoPreparation: videoPrep, bitmapCache: BitmapCache())
    }

    private func makeCoordinator(_ env: RenderEnvironment) -> ShelfHostCoordinator {
        ShelfHostCoordinator(
            environment: env, cellPool: CellPool(placeholderRenderer: env.placeholderRenderer),
            mediaDispatcher: MediaDispatcher(
                imageActor: env.imageActor, visibleBlockStore: env.visibleBlockStore,
                bitmapCache: env.bitmapCache, contentDeliveryObserver: nil, rasterDiagnosticsObserver: nil))
    }

    private func makeTable(ahead: Int? = nil) -> NodeTable {
        var node = ShelfNode(items: Array(0..<cardCount), id: \.self) { card in
            AsyncImageNode(url: URL(string: "https://warm.example.com/\(card).jpg")!, aspectRatio: 1)
        }.shelfHeight(140).cardWidth(140)
        if let ahead { node = node.prefetch(ahead: ahead) }
        return flatten(node, itemID: "feed-item")
    }

    private func shelfKey(of table: NodeTable) -> BlockKey {
        for node in table.nodes { if case .shelf(let d) = node { return d.shelfKey } }
        fatalError("no shelf node")
    }

    private func enter(
        _ coordinator: ShelfHostCoordinator, _ table: NodeTable, itemTop: CGFloat = 400, viewportTop: CGFloat = 0,
        width: CGFloat? = nil, cellWidth: CGFloat? = nil
    ) -> Bool {
        coordinator.updateResidency(
            tables: [table],
            itemFrames: [CGRect(x: 0, y: itemTop, width: cellWidth ?? width ?? feedWidth, height: 140)],
            viewportTop: viewportTop, viewportBottom: viewportTop + 667, lookahead: 333,
            workingRange: WorkingRange(capacity: 8), feedWidth: width ?? feedWidth, displayScale: 2)
    }

    /// Waits for the warm boundary to start on the slot's pipeline, then for its prefetches.
    private func settle(_ env: RenderEnvironment, key: BlockKey) async {
        guard let pipeline = env.shelfPool.slot(for: key)?.pipeline else { return XCTFail("shelf not resident") }
        var spins = 0
        while await pipeline.taskStartCount == 0 && spins < 200_000 { await Task.yield(); spins += 1 }
        await pipeline.waitForCurrentPrefetch()
    }

    private func requested(_ env: RenderEnvironment) async -> [URL] {
        await env.imageActor._testGetPrefetchedURLs()
    }

    func testEntryWarmsExactlyVisiblePlusAheadCards() async {
        let env = makeEnvironment()
        let coordinator = makeCoordinator(env)
        let table = makeTable()
        let key = shelfKey(of: table)
        await env.imageActor._testResetPrefetchedURLs()
        XCTAssertTrue(enter(coordinator, table))
        await settle(env, key: key)
        // 375pt shows cards at x = 0, 148, 296 (3 cards); default margin is 4 ahead.
        let urls = await requested(env)
        XCTAssertEqual(urls.count, 7, "one request per warmed card")
        XCTAssertEqual(Set(urls), Set((0..<7).map(url)))
    }

    func testWarmCountTracksWidthAndAheadMargin() async {
        let env = makeEnvironment()
        let coordinator = makeCoordinator(env)
        let table = makeTable(ahead: 1)
        let key = shelfKey(of: table)
        await env.imageActor._testResetPrefetchedURLs()
        _ = enter(coordinator, table, width: 700)
        await settle(env, key: key)
        // 700pt shows 5 cards (x = 0 ... 592); margin 1.
        let urls = await requested(env)
        XCTAssertEqual(urls.count, 6)
        XCTAssertEqual(Set(urls), Set((0..<6).map(url)))
    }

    func testShelfInNarrowGridCellWarmsAtCellWidth() async {
        let env = makeEnvironment()
        let coordinator = makeCoordinator(env)
        let table = makeTable(ahead: 1)
        let key = shelfKey(of: table)
        await env.imageActor._testResetPrefetchedURLs()
        _ = enter(coordinator, table, cellWidth: 180)
        await settle(env, key: key)
        // The cell's ring entry is not committed yet. A 180pt cell shows cards at x = 0, 148
        // (2 cards); margin 1. At the 375pt feed width it would have warmed 4.
        let urls = await requested(env)
        XCTAssertEqual(Set(urls), Set((0..<3).map(url)))
    }

    func testWarmStartsFromSavedOffset() async {
        let env = makeEnvironment()
        let coordinator = makeCoordinator(env)
        let table = makeTable()
        let key = shelfKey(of: table)
        env.shelfPool.recordOffset(1000, for: key)
        await env.imageActor._testResetPrefetchedURLs()
        _ = enter(coordinator, table)
        await settle(env, key: key)
        // At x = 1000..1375 cards 6...9 are visible; 2 behind, 4 ahead -> 4..<14.
        let urls = await requested(env)
        XCTAssertEqual(Set(urls), Set((4..<14).map(url)))
        XCTAssertFalse(urls.contains(url(0)), "the first cards are not warmed for a scrolled shelf")
    }

    func testStayingResidentAndReEntryDoNotRequestAgain() async {
        let env = makeEnvironment()
        let coordinator = makeCoordinator(env)
        let table = makeTable()
        let key = shelfKey(of: table)
        _ = enter(coordinator, table)
        await settle(env, key: key)
        await env.imageActor._testResetPrefetchedURLs()

        XCTAssertFalse(enter(coordinator, table), "still resident: nothing changes")
        XCTAssertTrue(enter(coordinator, table, itemTop: 5_000), "scrolled away: the shelf exits")
        XCTAssertNil(env.shelfPool.slot(for: key))
        XCTAssertTrue(enter(coordinator, table), "scrolled back: the shelf re-enters")
        await settle(env, key: key)
        let urls = await requested(env)
        XCTAssertTrue(urls.isEmpty, "decoded cards are served from the image cache: \(urls)")
    }

    func testOffWindowShelfIssuesNothing() async {
        let env = makeEnvironment()
        let coordinator = makeCoordinator(env)
        await env.imageActor._testResetPrefetchedURLs()
        XCTAssertFalse(enter(coordinator, makeTable(), itemTop: 5_000))
        XCTAssertEqual(env.shelfPool.residentCount, 0)
        let urls = await requested(env)
        XCTAssertTrue(urls.isEmpty)
    }

    func testHostCreatedAfterWarmFindsRingEntriesCommitted() async {
        let env = makeEnvironment()
        let coordinator = makeCoordinator(env)
        let table = makeTable()
        let key = shelfKey(of: table)
        _ = enter(coordinator, table)
        await settle(env, key: key)
        let ring = env.shelfPool.slot(for: key)!.workingRange
        for card in 0..<7 {
            XCTAssertNotNil(ring.entry(at: card), "card \(card) laid out before the host exists")
        }
    }
}
#endif
