// ShelfImagePrefetchTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
import os
@testable import VelocityUI

/// Serves a 2x2 JPEG synchronously for any URL.
private final class InstantImageProtocol: URLProtocol {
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

/// Image cards in a shelf must be requested before they are on screen: sideways (ahead window) and
/// on vertical entry (residency), and never for a shelf outside the residency window.
@MainActor
final class ShelfImagePrefetchTests: XCTestCase {

    private let shelfKey = BlockKey(itemID: "feed", blockID: BlockID("shelf-A"))
    private let config = ShelfController.Configuration(cardWidth: 140, height: 140, spacing: 8)
    private let viewport: CGFloat = 320
    private let cardCount = 30

    private func url(_ card: Int) -> URL { URL(string: "https://img.example.com/\(card).jpg")! }

    private func makeEnvironment() -> RenderEnvironment {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [InstantImageProtocol.self]
        let session = URLSession(configuration: cfg)
        let dc = DimensionCache(session: session)
        let videoPrep = VideoPreparationActor()
        return RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(session: session, dimensionCache: dc), gifActor: GIFActor(),
            videoController: VideoController(videoPreparation: videoPrep),
            videoPreparation: videoPrep, bitmapCache: BitmapCache())
    }

    private func imageCards(shelf: BlockKey) -> [NodeTable] {
        (0..<cardCount).map { card in
            flatten(AsyncImageNode(url: url(card), aspectRatio: 1, contentMode: .fill),
                    itemID: ShelfCardID(shelf: shelf, card: card))
        }
    }

    private func makeController(env: RenderEnvironment) -> ShelfController {
        let slot = env.shelfPool.acquire(for: shelfKey)!
        return ShelfController(
            slot: slot, tables: imageCards(shelf: shelfKey), configuration: config,
            viewportWidth: viewport, displayScale: 2, environment: env)
    }

    private func hasContents(_ cell: RenderCell) -> Bool {
        cell.sublayers.values.contains { $0.contents != nil }
    }

    /// Waits for the pipeline batch the last scroll step spawned, then for its prefetches.
    private func settle(_ pipeline: RenderPipeline, startedBefore: Int) async {
        var spins = 0
        while await pipeline.taskStartCount <= startedBefore && spins < 200_000 {
            await Task.yield(); spins += 1
        }
        await pipeline.waitForCurrentPrefetch()
    }

    func testCardsEnteringViewSideways_haveDecodedImageAtMount() async {
        let env = makeEnvironment()
        let controller = makeController(env: env)
        let pipeline = controller.slot.pipeline
        var missed: [Int] = []
        var x: CGFloat = 0
        while x < 900 {
            let before = await pipeline.taskStartCount
            let spawnedBefore = controller.boundaryTaskSpawnCount
            let mountedBefore = Set(controller.visibleCells.keys)
            controller.scrollOffsetDidChange(x)
            for (index, cell) in controller.visibleCells where !mountedBefore.contains(index) {
                if x > 0 && !hasContents(cell) { missed.append(index) }
            }
            if controller.boundaryTaskSpawnCount > spawnedBefore { await settle(pipeline, startedBefore: before) }
            x += 40
        }
        XCTAssertEqual(missed, [], "cards that entered the viewport without a decoded image")
    }

    /// A repair or layout-cache hit can fill a ring slot before the boundary batch runs; that card
    /// must still get its image request from the boundary.
    func testCardsAlreadyCommittedToTheRingStillGetImageRequests() async {
        let env = makeEnvironment()
        let slot = env.shelfPool.acquire(for: shelfKey)!
        let tables = imageCards(shelf: shelfKey)
        for index in 0..<5 {
            let layout = await measureNode(
                tables[index], nodeIndex: 0, width: 140, textPool: env.textPool, formulaCache: env.formulaCache)
            slot.workingRange.commit(layout, extractFragments(table: tables[index], layout: layout), at: index)
        }
        await env.imageActor._testResetPrefetchedURLs()
        await slot.pipeline.onIndexBoundary(
            warmRange: 0..<8, leadingIndex: 0, workingRange: slot.workingRange, tables: tables,
            availableWidth: 140, scale: 2)
        await slot.pipeline.waitForCurrentPrefetch()
        let requested = Set(await env.imageActor._testGetPrefetchedURLs())
        for card in 0..<8 { XCTAssertTrue(requested.contains(url(card)), "card \(card) not requested") }
    }

    func testShelfOutsideResidencyWindowIssuesNoImageRequests() async {
        let env = makeEnvironment()
        let coordinator = ShelfHostCoordinator(
            environment: env, cellPool: CellPool(placeholderRenderer: env.placeholderRenderer),
            mediaDispatcher: MediaDispatcher(
                imageActor: env.imageActor, visibleBlockStore: env.visibleBlockStore,
                bitmapCache: env.bitmapCache, contentDeliveryObserver: nil, rasterDiagnosticsObserver: nil))
        let table = flatten(
            ShelfNode(items: Array(0..<cardCount), id: \.self) { card in
                AsyncImageNode(url: URL(string: "https://img.example.com/\(card).jpg")!, aspectRatio: 1)
            }.shelfHeight(140).cardWidth(140),
            itemID: "far-feed-item")
        await env.imageActor._testResetPrefetchedURLs()
        let changed = coordinator.updateResidency(
            tables: [table], itemFrames: [CGRect(x: 0, y: 5_000, width: 375, height: 140)],
            viewportTop: 0, viewportBottom: 667, lookahead: 333,
            workingRange: WorkingRange(capacity: 8), feedWidth: 375, displayScale: 2)
        XCTAssertFalse(changed)
        XCTAssertEqual(env.shelfPool.residentCount, 0, "an off-window shelf holds no slot")
        let requested = await env.imageActor._testGetPrefetchedURLs()
        XCTAssertTrue(requested.isEmpty, "no decode work for an off-window shelf")
    }

    func testAheadWindowCardsAreRequestedBeforeTheyAreVisible() async {
        let env = makeEnvironment()
        let controller = makeController(env: env)
        let pipeline = controller.slot.pipeline
        await env.imageActor._testResetPrefetchedURLs()
        let before = await pipeline.taskStartCount
        controller.scrollOffsetDidChange(0)
        await settle(pipeline, startedBefore: before)
        let visible = LayoutAxis.horizontal.visibleIndexRange(in: controller.frames, start: 0, end: viewport)
        let requested = Set(await env.imageActor._testGetPrefetchedURLs())
        // Visible cards may be served by the mount-time fetch instead, so only the ahead cards count.
        for card in visible.upperBound..<(visible.upperBound + controller.configuration.warmAhead) {
            XCTAssertTrue(requested.contains(url(card)), "card \(card) not requested")
        }
        XCTAssertNil(controller.visibleCells[visible.upperBound], "ahead cards are requested, not mounted")
    }
}
#endif
