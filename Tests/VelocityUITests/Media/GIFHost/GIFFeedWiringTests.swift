// GIFFeedWiringTests.swift

#if canImport(UIKit)
import CoreGraphics
import XCTest
@testable import VelocityUI

/// `.gif` rows in a real `FeedScrollView`: placeholder, frames from the driver, recycle safety,
/// unregister on scroll-off, and one fetch per URL. The driver runs on a fake clock with manual
/// ticks; waits are poll-until-state loops, never sleeps.
@MainActor
final class GIFFeedWiringTests: XCTestCase {
    private struct Row: Identifiable, Sendable, Equatable {
        let id: Int
        var variant = 0
    }

    private final class Clock {
        var time: TimeInterval = 100
    }

    /// Holds every decode until opened, so the placeholder can be checked before any frame exists.
    private actor DecodeGate {
        private var isOpen = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func wait() async {
            if isOpen { return }
            await withCheckedContinuation { waiters.append($0) }
        }

        func open() {
            isOpen = true
            waiters.forEach { $0.resume() }
            waiters.removeAll()
        }
    }

    private var files: [URL] = []
    private let clock = Clock()
    private static let blurHash = "LEHV6nWB2yk8pyo0adR*.7kCMdnj"

    override func tearDown() async throws {
        for url in files { try? FileManager.default.removeItem(at: url) }
        files.removeAll()
        try await super.tearDown()
    }

    // MARK: - Fixtures

    /// Palette index that encodes `row`; palette red channel == index for indices >= 4.
    private static func colorIndex(_ row: Int) -> UInt8 { UInt8(4 + (row % 50) * 4) }

    private func write(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        try data.write(to: url)
        files.append(url)
        return url
    }

    /// Animated pattern GIF, 40x40, 0.1 s a frame.
    private func patternGIF(frames: Int = 4) throws -> URL {
        try write(SpikeGIF.build(
            width: 40, height: 40, frames: (0..<frames).map { SpikeGIF.patternFrame(size: 40, index: $0) }))
    }

    /// Two-frame GIF filled with one color that identifies `row`.
    private func solidGIF(row: Int) throws -> URL {
        let px = [UInt8](repeating: Self.colorIndex(row), count: 16 * 16)
        let frame = SpikeGIFFrame(width: 16, height: 16, indices: px)
        return try write(SpikeGIF.build(width: 16, height: 16, frames: [frame, frame]))
    }

    private func makeDriver(_ gifActor: GIFActor) -> GIFPlaybackDriver {
        let clock = self.clock
        return GIFPlaybackDriver(
            gifActor: gifActor, notificationCenter: NotificationCenter(),
            signals: GIFPlaybackSignals { false }, usesDisplayLink: false, now: { clock.time })
    }

    private func makeFeed(
        driver: GIFPlaybackDriver, rows: Int, builder: @escaping @MainActor (Row) -> any RenderNode
    ) -> FeedScrollView<Row> {
        let dc = DimensionCache()
        let prep = VideoPreparationActor()
        let env = RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(dimensionCache: dc), gifActor: driver.gifActor,
            videoController: VideoController(videoPreparation: prep, maxAttached: 1), videoPreparation: prep,
            bitmapCache: BitmapCache(), notificationCenter: NotificationCenter(), gifPlayback: driver)
        let feed = FeedScrollView<Row>(
            environment: env, frame: CGRect(x: 0, y: 0, width: 375, height: 667),
            notificationCenter: NotificationCenter())
        feed.itemEquals = { $0 == $1 }
        feed.cellBuilder = builder
        feed.items = (0..<rows).map { Row(id: $0) }
        return feed
    }

    /// Lays out, lets driver tasks land, and ticks until `condition` holds.
    private func settle(
        _ feed: FeedScrollView<Row>, _ driver: GIFPlaybackDriver, _ message: String,
        until condition: () -> Bool
    ) async {
        var spins = 0
        while !condition() && spins < 20_000 {
            feed.layoutSubviews()
            await driver._testSettle()
            driver.tick()
            await Task.yield()
            spins += 1
        }
        XCTAssertTrue(condition(), message)
    }

    private func scroll(_ feed: FeedScrollView<Row>, to y: CGFloat) {
        feed.contentOffset = CGPoint(x: 0, y: y)
        feed.layoutSubviews()
    }

    private func host(_ feed: FeedScrollView<Row>, row: Int) -> GIFCellHost? {
        feed.visibleCells[row]?.gifHosts.values.first
    }

    private func mountedGIFKeys(_ feed: FeedScrollView<Row>) -> Set<BlockKey> {
        Set(feed.mediaRefs.filter { $0.kind == .gif && feed.visibleCells[$0.itemIndex] != nil }.map(\.key))
    }

    /// Red channel of the center pixel; the frames are opaque, so premultiplication changes nothing.
    private static func centerRed(_ image: CGImage) -> Int {
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(
            data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2,
                                   width: CGFloat(image.width), height: CGFloat(image.height)))
        return Int(px[0])
    }

    // MARK: - Tests

    func testMountShowsPlaceholderThenAnimatedFrames() async throws {
        let url = try patternGIF()
        let actor = GIFActor(budget: .standard)
        let gate = DecodeGate()
        await actor._testSetDecodeBodyGate { await gate.wait() }
        let driver = makeDriver(actor)
        let feed = makeFeed(driver: driver, rows: 6) { row -> any RenderNode in
            if row.id == 0 { return AsyncGIFNode(url: url, aspectRatio: 1, blurHash: Self.blurHash) }
            return AsyncImageNode(url: nil, aspectRatio: 3)
        }
        var spins = 0
        while host(feed, row: 0)?.registeredKey == nil && spins < 20_000 {
            feed.layoutSubviews()
            await Task.yield()
            spins += 1
        }
        let gifHost = try XCTUnwrap(host(feed, row: 0))
        XCTAssertFalse(gifHost.showsFrame, "decodes are gated, so no frame yet")
        let poster = gifHost.frameLayer.contents
        XCTAssertNotNil(poster, "BlurHash placeholder paints synchronously on mount")
        XCTAssertTrue(feed.visibleCells[0]?.isPlaceholderVisible == false, "the cell reveals at once")

        await gate.open()
        await settle(feed, driver, "the driver shows a real frame") { gifHost.showsFrame }
        let key = try XCTUnwrap(gifHost.registeredKey)
        XCTAssertEqual(driver._testRegisteredKeys(), [key])
        XCTAssertEqual(mountedGIFKeys(feed), [key], "registered under the tracker's key")
        let first = gifHost.frameLayer.contents as AnyObject?
        XCTAssertFalse(first === (poster as AnyObject?), "a frame replaced the placeholder")
        XCTAssertTrue(driver._testIsPlaying(key))

        clock.time += 0.15
        await settle(feed, driver, "time moves the animation on") {
            (driver._testShownIndex(key) ?? 0) > 0
        }
        XCTAssertFalse((gifHost.frameLayer.contents as AnyObject?) === first, "the shown frame changed")
    }

    func testFastScrollNeverShowsAnotherItemsFrame() async throws {
        let urls = try (0..<50).map { try solidGIF(row: $0) }
        let driver = makeDriver(GIFActor(budget: .standard))
        let feed = makeFeed(driver: driver, rows: 50) { row -> any RenderNode in
            AsyncGIFNode(url: urls[row.id], aspectRatio: 2.5)
        }
        feed.layoutSubviews()
        var checked = 0
        func checkMountedFrames() {
            for (index, cell) in feed.visibleCells {
                guard let gifHost = cell.gifHosts.values.first, gifHost.showsFrame else { continue }
                let image = gifHost.frameLayer.contents as! CGImage
                XCTAssertEqual(Self.centerRed(image), Int(Self.colorIndex(index)), accuracy: 2, "row \(index)")
                if let key = gifHost.registeredKey { XCTAssertEqual(key.itemID, cell.currentItemID) }
                checked += 1
            }
        }
        await settle(feed, driver, "first screen shows frames") {
            feed.visibleCells.values.contains { $0.gifHosts.values.first?.showsFrame == true }
        }
        let bottom = feed.contentSize.height - feed.bounds.height
        for direction in [1.0, -1.0] {
            var y: CGFloat = direction > 0 ? 0 : bottom
            while direction > 0 ? y < bottom : y > 0 {
                y = min(max(y + direction * 230, 0), bottom)
                scroll(feed, to: y)
                // Let only some results land, so late frames race the recycles.
                await Task.yield()
                clock.time += 0.05
                driver.tick()
                checkMountedFrames()
            }
        }
        await settle(feed, driver, "every mounted row ends up on its own frame") {
            feed.visibleCells.values.allSatisfy { $0.gifHosts.values.first?.showsFrame == true }
        }
        checkMountedFrames()
        XCTAssertGreaterThan(checked, 0)
        XCTAssertEqual(driver._testRegisteredKeys(), mountedGIFKeys(feed))
    }

    func testScrolledOffGIFUnregistersAndStopsItsPlayer() async throws {
        let url = try patternGIF()
        let driver = makeDriver(GIFActor(budget: .standard))
        let feed = makeFeed(driver: driver, rows: 30) { row -> any RenderNode in
            if row.id == 0 { return AsyncGIFNode(url: url, aspectRatio: 1) }
            return AsyncImageNode(url: nil, aspectRatio: 3)
        }
        feed.layoutSubviews()
        await settle(feed, driver, "row 0 plays") { host(feed, row: 0)?.showsFrame == true && driver._testWantsTicks() }
        let key = try XCTUnwrap(host(feed, row: 0)?.registeredKey)

        scroll(feed, to: feed.contentSize.height - feed.bounds.height)
        await settle(feed, driver, "row 0 is gone from the driver") { driver._testEntryCount() == 0 }
        XCTAssertTrue(driver._testRegisteredKeys().isEmpty)
        XCTAssertFalse(driver._testIsPlaying(key))
        XCTAssertFalse(driver._testWantsTicks(), "nothing left to animate, so the link stops")
        XCTAssertNil(driver._testLink().flatMap { $0.isRunning ? $0 : nil })
    }

    func testTwoRowsWithTheSameURLFetchOnce() async throws {
        let url = try patternGIF()
        let actor = GIFActor(budget: .standard)
        let driver = makeDriver(actor)
        let feed = makeFeed(driver: driver, rows: 6) { row -> any RenderNode in
            if row.id < 2 { return AsyncGIFNode(url: url, aspectRatio: 2) }
            return AsyncImageNode(url: nil, aspectRatio: 3)
        }
        feed.layoutSubviews()
        await settle(feed, driver, "both rows show frames") {
            host(feed, row: 0)?.showsFrame == true && host(feed, row: 1)?.showsFrame == true
        }
        XCTAssertEqual(driver._testRegisteredKeys().count, 2, "two players, one per row")
        let fetches = await actor._testFetchCount()
        XCTAssertEqual(fetches, 1, "the bytes are fetched once for both rows")
    }

    func testURLChangeRestartsButSameURLAppearanceChangeKeepsThePlayer() async throws {
        let first = try patternGIF(frames: 4)
        let second = try patternGIF(frames: 3)
        let driver = makeDriver(GIFActor(budget: .standard))
        let feed = makeFeed(driver: driver, rows: 4) { row -> any RenderNode in
            if row.id == 0 {
                let url = row.variant == 2 ? second : first
                return AsyncGIFNode(url: url, aspectRatio: 1).loopCount(row.variant == 1 ? 5 : 0)
            }
            return AsyncImageNode(url: nil, aspectRatio: 3)
        }
        feed.layoutSubviews()
        await settle(feed, driver, "row 0 plays") { host(feed, row: 0)?.showsFrame == true }
        let key = try XCTUnwrap(host(feed, row: 0)?.registeredKey)
        clock.time += 0.15
        await settle(feed, driver, "row 0 advanced") { (driver._testShownIndex(key) ?? 0) > 0 }
        let generation = driver._testGeneration(key)

        feed.items = [Row(id: 0, variant: 1)] + (1..<4).map { Row(id: $0) }
        feed.layoutSubviews()
        await driver._testSettle()
        XCTExpectFailure("VelocityUI-6c9f: appearance-only changes do not reach mounted cells yet") {
            XCTAssertEqual(host(feed, row: 0)?.descriptor.loopCount, 5, "the appearance change reached the cell")
        }
        XCTAssertEqual(driver._testGeneration(key), generation, "same URL keeps the running player")
        XCTAssertTrue(host(feed, row: 0)?.showsFrame == true, "no flash back to the placeholder")

        feed.items = [Row(id: 0, variant: 2)] + (1..<4).map { Row(id: $0) }
        await settle(feed, driver, "a new URL resets the player") {
            (driver._testGeneration(key) ?? 0) > (generation ?? 0) && host(feed, row: 0)?.showsFrame == true
        }
        XCTAssertEqual(host(feed, row: 0)?.descriptor.url, second)
    }

    func testShelfCardsPlayAndReleaseWhenTheShelfLeaves() async throws {
        let url = try patternGIF()
        let driver = makeDriver(GIFActor(budget: .standard))
        let feed = makeFeed(driver: driver, rows: 40) { row -> any RenderNode in
            if row.id == 0 {
                return ShelfNode(items: Array(0..<3), id: \.self) { _ in
                    VStackNode { AsyncGIFNode(url: url, aspectRatio: 1) }
                }.shelfHeight(150).cardWidth(150)
            }
            return AsyncImageNode(url: nil, aspectRatio: 3.5)
        }
        feed.layoutSubviews()
        await settle(feed, driver, "three shelf cards register and play") {
            driver._testRegisteredKeys().count == 3
                && driver._testRegisteredKeys().allSatisfy { driver._testShownIndex($0) != nil }
        }
        scroll(feed, to: feed.contentSize.height - feed.bounds.height)
        await settle(feed, driver, "shelf release forgets every card") { driver._testEntryCount() == 0 }
        XCTAssertFalse(driver._testWantsTicks())
    }

    /// Cell level, so it does not depend on the feed delivering appearance-only changes (6c9f).
    func testSameURLDescriptorChangeOnTheCellKeepsThePlayerAndAppliesTheNewLoopCount() async throws {
        let url = try patternGIF()
        let driver = makeDriver(GIFActor(budget: .standard))
        let cell = RenderCell()
        cell.gifPlayback = driver
        cell.layer.bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        cell.prepareForReuse(for: AnyHashable("item"))
        let key = BlockKey(itemID: "item", index: 0)
        func mount(_ descriptor: GIFDescriptor) {
            let fragment = Fragment(
                id: 0, content: .gif(descriptor), frame: CGRect(x: 0, y: 0, width: 100, height: 100))
            cell.applyLayout([fragment])
            cell.syncGIFRegistration(nodeIndex: 0, key: key, scale: 1)
        }
        func descriptor(loop: Int, corner: CGFloat = 0) -> GIFDescriptor {
            GIFDescriptor(url: url, loopCount: loop, autoplay: true, layoutHash: 0, appearanceHash: loop,
                          cornerRadius: corner)
        }
        driver.mediaDidMount(key, kind: .gif)
        mount(descriptor(loop: 0))
        driver.mediaVisibilityDidChange(key, bucket: 10)
        var spins = 0
        while cell.gifHosts[0]?.showsFrame != true && spins < 1_000 {
            await driver._testSettle()
            driver.tick()
            spins += 1
        }
        let gifHost = try XCTUnwrap(cell.gifHosts[0])
        XCTAssertTrue(gifHost.showsFrame)
        let generation = driver._testGeneration(key)

        mount(descriptor(loop: 5))
        XCTAssertTrue(cell.gifHosts[0] === gifHost, "same host, same layers")
        XCTAssertEqual(driver._testGeneration(key), generation, "a loop-count change keeps the player")
        XCTAssertEqual(driver.entries[key]?.loopLimit, 5, "and the driver got the new loop count")
        XCTAssertTrue(gifHost.showsFrame, "the frame stays; no flash to the placeholder")

        mount(descriptor(loop: 5, corner: 8))
        XCTAssertGreaterThan(driver._testGeneration(key) ?? 0, generation ?? 0, "rounding is baked in, so it rebuilds")
    }
}
#endif
