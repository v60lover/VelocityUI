// GIFAcceptanceTests.swift

#if canImport(UIKit)
import UIKit
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

/// End-to-end GIF behaviour in a real `FeedScrollView`: a 3-column grid of 60 GIFs, a feed with a
/// GIF shelf, memory warning mid-scroll, background/foreground and Reduce Motion. Every step logs
/// one `[GIFAcceptance]` line (mounted, registered, playing, resident bytes) so a failing run
/// shows where it diverged. The driver runs on a fake clock with manual ticks.
@MainActor
final class GIFAcceptanceTests: XCTestCase {
    private struct Tile: Identifiable, Sendable, Equatable { let id: Int }

    private final class Rig {
        var time: TimeInterval = 100
        var reduceMotion = false
    }

    private let rig = Rig()
    private let center = NotificationCenter()
    private var files: [URL] = []

    override func tearDown() async throws {
        for url in files { try? FileManager.default.removeItem(at: url) }
        files.removeAll()
        try await super.tearDown()
    }

    // MARK: - Fixtures

    /// `count` distinct 64x64 GIFs of 8 frames, 0.1 s each.
    private func gifs(_ count: Int) throws -> [URL] {
        try (0..<count).map { n in
            let frames = (0..<8).map { SpikeGIF.patternFrame(size: 64, index: $0 + n * 8) }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("accept-\(UUID().uuidString).gif")
            try SpikeGIF.build(width: 64, height: 64, frames: frames).write(to: url)
            files.append(url)
            return url
        }
    }

    private struct Rigged {
        let feed: FeedScrollView<Tile>
        let driver: GIFPlaybackDriver
        let actor: GIFActor
    }

    private func makeFeed(
        tiles: Int, grid: Bool, evicted: XCTestExpectation? = nil,
        builder: @escaping @MainActor (Tile) -> any RenderNode
    ) -> Rigged {
        let rig = self.rig
        let actor = GIFActor(budget: .standard)
        let driver = GIFPlaybackDriver(
            gifActor: actor, notificationCenter: center,
            signals: GIFPlaybackSignals { rig.reduceMotion }, usesDisplayLink: false, now: { rig.time })
        let dc = DimensionCache()
        let prep = VideoPreparationActor()
        let env = RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(dimensionCache: dc), gifActor: actor,
            videoController: VideoController(videoPreparation: prep, maxAttached: 1), videoPreparation: prep,
            bitmapCache: BitmapCache(), notificationCenter: center,
            evictionObserver: { target in if target == .gifActor { evicted?.fulfill() } },
            gifPlayback: driver)
        let feed = FeedScrollView<Tile>(
            environment: env, frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            layoutProvider: grid ? GridLayoutProvider(columns: 3, spacing: 2) : nil,
            notificationCenter: center)
        feed.cellBuilder = builder
        feed.items = (0..<tiles).map { Tile(id: $0) }
        return Rigged(feed: feed, driver: driver, actor: actor)
    }

    // MARK: - Helpers

    private func mountedKeys(_ feed: FeedScrollView<Tile>) -> Set<BlockKey> {
        Set(feed.mediaRefs.filter { $0.kind == .gif && feed.visibleCells[$0.itemIndex] != nil }.map(\.key))
    }

    private func hosts(_ feed: FeedScrollView<Tile>) -> [GIFCellHost] {
        feed.visibleCells.values.flatMap { $0.gifHosts.values }
    }

    /// One log line per step; returns the stats it printed.
    @discardableResult
    private func log(_ step: String, _ r: Rigged) async -> GIFActorStats {
        let stats = await r.actor.stats()
        let registered = r.driver._testRegisteredKeys()
        let playing = registered.filter { r.driver._testIsPlaying($0) }.count
        print(String(
            format: "[GIFAcceptance] %@ y=%.0f mounted=%d registered=%d playing=%d players=%d resident=%.2fMB "
                + "ceiling=%.0fMB fetches=%d decodes=%d warnings=%d",
            step, r.feed.contentOffset.y, mountedKeys(r.feed).count, registered.count, playing,
            stats.playerCount, Double(stats.residentBytes) / 1_048_576,
            Double(stats.budget.feedCeilingBytes) / 1_048_576, stats.fetchCount, stats.decodeCount,
            stats.memoryWarningCount))
        return stats
    }

    /// Lays out, lets driver work land, ticks; until `condition` holds.
    private func settle(_ r: Rigged, _ message: String, until condition: () -> Bool) async {
        var spins = 0
        while !condition() && spins < 20_000 {
            r.feed.layoutSubviews()
            await r.driver._testSettle()
            r.driver.tick()
            await Task.yield()
            spins += 1
        }
        XCTAssertTrue(condition(), message)
    }

    private func allVisibleShowFrames(_ r: Rigged) -> Bool {
        let shown = hosts(r.feed)
        return !shown.isEmpty && shown.allSatisfy(\.showsFrame)
    }

    private func advance(_ r: Rigged, by seconds: TimeInterval) async {
        rig.time += seconds
        r.driver.tick()
        await r.driver._testSettle()
    }

    private func shownIndices(_ r: Rigged) -> [BlockKey: Int] {
        var result: [BlockKey: Int] = [:]
        for key in r.driver._testRegisteredKeys() { result[key] = r.driver._testShownIndex(key) }
        return result
    }

    // MARK: - Tests

    func testGridOf60GIFsStaysUnderBudgetAndTracksMountedCellsWhileScrolling() async throws {
        let urls = try gifs(60)
        let r = makeFeed(tiles: 60, grid: true) { tile in
            AsyncGIFNode(url: urls[tile.id], aspectRatio: 1, contentMode: .fill)
        }
        r.feed.layoutSubviews()
        await settle(r, "first screen animates") { allVisibleShowFrames(r) }
        await log("first-screen", r)

        // contentSize starts from estimates and shrinks as rows measure, so re-read it every step.
        var bottom: CGFloat { max(0, r.feed.contentSize.height - r.feed.bounds.height) }
        var y: CGFloat = 0
        var step = 0
        while y < bottom {
            y = min(y + 260, bottom)
            r.feed.contentOffset = CGPoint(x: 0, y: y)
            r.feed.layoutSubviews()
            await advance(r, by: 0.05)
            let stats = await log("scroll-\(step)", r)
            XCTAssertLessThanOrEqual(stats.residentBytes, stats.budget.feedCeilingBytes, "feed ceiling, step \(step)")
            // A cell whose layout is still pending registers one pass later; never the other way round.
            XCTAssertTrue(r.driver._testRegisteredKeys().isSubset(of: mountedKeys(r.feed)), "registered ⊆ mounted, step \(step)")
            step += 1
        }
        await settle(r, "last screen animates") { allVisibleShowFrames(r) }
        await settle(r, "every mounted GIF is registered") { r.driver._testRegisteredKeys() == mountedKeys(r.feed) }
        let before = shownIndices(r)
        await advance(r, by: 0.15)
        await settle(r, "last screen keeps animating") {
            shownIndices(r).contains { key, index in before[key] != nil && before[key] != index }
        }
        let end = await log("end", r)
        XCTAssertEqual(end.playerCount, mountedKeys(r.feed).count, "players exist only for mounted GIFs")
        // A fast step can pass a row before it mounts, so it may never fetch; none may fetch twice.
        XCTAssertLessThanOrEqual(end.fetchCount, 60, "no GIF is fetched twice, even after scrolling past")
        XCTAssertGreaterThan(end.fetchCount, 50)
    }

    func testMemoryWarningMidScrollShrinksRingsAndPlaybackRecovers() async throws {
        let urls = try gifs(30)
        let evicted = expectation(description: "GIFActor evicted")
        let r = makeFeed(tiles: 30, grid: true, evicted: evicted) { tile in
            AsyncGIFNode(url: urls[tile.id], aspectRatio: 1)
        }
        r.feed.layoutSubviews()
        await settle(r, "first screen animates") { allVisibleShowFrames(r) }
        for _ in 0..<4 { await advance(r, by: 0.1) }
        r.feed.contentOffset = CGPoint(x: 0, y: 300)
        r.feed.layoutSubviews()
        await r.driver._testSettle()
        let before = await log("before-warning", r)

        center.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        await fulfillment(of: [evicted], timeout: 5)
        let after = await log("after-warning", r)
        XCTAssertEqual(after.memoryWarningCount, 1)
        XCTAssertLessThanOrEqual(after.residentBytes, before.residentBytes, "eviction never grows memory")
        for key in r.driver._testRegisteredKeys() {
            let resident = await r.actor._testResidentIndices(for: key)
            XCTAssertLessThanOrEqual(resident.count, 1, "every ring keeps at most its current frame")
            XCTAssertLessThanOrEqual(r.driver._testMainFrameCount(key), 1, "main side keeps only the shown frame")
        }
        XCTAssertTrue(allVisibleShowFrames(r), "no cell goes blank")

        let indices = shownIndices(r)
        await settle(r, "playback continues after the warning") {
            rig.time += 0.05
            return shownIndices(r).contains { key, index in indices[key] != nil && indices[key] != index }
        }
        await log("recovered", r)
    }

    func testBackgroundPausesEveryGIFAndForegroundResumes() async throws {
        let urls = try gifs(12)
        let r = makeFeed(tiles: 12, grid: true) { tile in AsyncGIFNode(url: urls[tile.id], aspectRatio: 1) }
        r.feed.layoutSubviews()
        await settle(r, "first screen animates") { allVisibleShowFrames(r) && r.driver._testWantsTicks() }

        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertFalse(r.driver._testWantsTicks(), "nothing animates in the background")
        let frozen = shownIndices(r)
        for _ in 0..<5 { await advance(r, by: 0.1) }
        XCTAssertEqual(shownIndices(r), frozen, "frames hold while backgrounded")
        await log("background", r)

        center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        XCTAssertTrue(r.driver._testWantsTicks())
        await settle(r, "frames move again in the foreground") {
            rig.time += 0.05
            return shownIndices(r) != frozen
        }
        await log("foreground", r)
    }

    func testReduceMotionFreezesOnFrameZeroAndTurningItOffResumes() async throws {
        let urls = try gifs(12)
        let r = makeFeed(tiles: 12, grid: true) { tile in AsyncGIFNode(url: urls[tile.id], aspectRatio: 1) }
        r.feed.layoutSubviews()
        await settle(r, "first screen animates") { allVisibleShowFrames(r) }
        await settle(r, "some GIF moves past frame 0") {
            rig.time += 0.05
            return shownIndices(r).values.contains { $0 > 0 }
        }

        rig.reduceMotion = true
        center.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        await settle(r, "every GIF shows frame 0") { shownIndices(r).values.allSatisfy { $0 == 0 } }
        XCTAssertFalse(r.driver._testWantsTicks())
        for _ in 0..<5 { await advance(r, by: 0.1) }
        XCTAssertTrue(shownIndices(r).values.allSatisfy { $0 == 0 }, "Reduce Motion holds frame 0")
        await log("reduce-motion-on", r)

        rig.reduceMotion = false
        center.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        await settle(r, "animation resumes") {
            rig.time += 0.05
            return shownIndices(r).values.contains { $0 > 0 }
        }
        await log("reduce-motion-off", r)
    }

    func testFeedWithGIFShelfPlaysCardsAndReleasesThemOffScreen() async throws {
        let urls = try gifs(8)
        let r = makeFeed(tiles: 40, grid: false) { tile -> any RenderNode in
            if tile.id == 1 {
                return ShelfNode(items: Array(0..<8), id: \.self) { card in
                    VStackNode { AsyncGIFNode(url: urls[card], aspectRatio: 1) }
                }.shelfHeight(140).cardWidth(140)
            }
            return AsyncImageNode(url: nil, aspectRatio: 3)
        }
        r.feed.layoutSubviews()
        await settle(r, "visible shelf cards play") {
            let keys = r.driver._testRegisteredKeys()
            return keys.count >= 2 && keys.allSatisfy { r.driver._testShownIndex($0) != nil }
        }
        let onScreen = await log("shelf-visible", r)
        XCTAssertLessThan(onScreen.playerCount, 8, "only cards near the viewport get players")

        r.feed.contentOffset = CGPoint(x: 0, y: r.feed.contentSize.height - r.feed.bounds.height)
        r.feed.layoutSubviews()
        await settle(r, "shelf cards released") { r.driver._testEntryCount() == 0 }
        await r.driver._testSettle()
        var stats = await r.actor.stats()
        var spins = 0
        while stats.playerCount > 0 && spins < 1_000 {
            await Task.yield()
            stats = await r.actor.stats()
            spins += 1
        }
        await log("shelf-gone", r)
        XCTAssertEqual(stats.playerCount, 0, "actor players released")
        XCTAssertEqual(stats.residentBytes, 0, "no frames left resident")
    }
}
#endif
