// GIFPlaybackDriverTests.swift

#if canImport(UIKit)
import CoreGraphics
import UIKit
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

/// Records what the driver shows. Frames are told apart by identity.
@MainActor
private final class RecordingGIFHost: GIFSurfaceHost {
    var shown: [CGImage] = []
    func showGIFFrame(_ image: CGImage) { shown.append(image) }
}

/// Fake clock and system switches, read by the driver through injected closures.
@MainActor
private final class DriverRig {
    var time: TimeInterval = 100
    var reduceMotion = false
}

/// Playback driver against a real `GIFActor` and file:// fixtures. Time is a fake clock and ticks
/// are manual; `_testSettle()` is the only wait, so nothing depends on scheduling luck.
@MainActor
final class GIFPlaybackDriverTests: XCTestCase {
    private var files: [URL] = []
    private let center = NotificationCenter()
    private let rig = DriverRig()

    override func tearDown() async throws {
        for url in files { try? FileManager.default.removeItem(at: url) }
        files.removeAll()
        try await super.tearDown()
    }

    // MARK: - Helpers

    /// `frames` full-canvas 40x40 frames, 0.1 s each.
    private func gif(frames: Int) throws -> URL {
        let data = SpikeGIF.build(
            width: 40, height: 40, frames: (0..<frames).map { SpikeGIF.patternFrame(size: 40, index: $0) })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        try data.write(to: url)
        files.append(url)
        return url
    }

    private func makeDriver(displayLink: Bool = false) -> GIFPlaybackDriver {
        let rig = self.rig
        return GIFPlaybackDriver(
            gifActor: GIFActor(budget: .standard), notificationCenter: center,
            signals: GIFPlaybackSignals { rig.reduceMotion },
            usesDisplayLink: displayLink, now: { rig.time })
    }

    private func descriptor(_ url: URL, autoplay: Bool = true, loopCount: Int = 0) -> GIFDescriptor {
        GIFDescriptor(
            url: url, loopCount: loopCount, autoplay: autoplay, layoutHash: 0, appearanceHash: 0,
            contentMode: VContentMode.fill.rawValue)
    }

    private func key(_ id: String) -> BlockKey { BlockKey(itemID: id, index: 0) }

    /// Mounts, registers and settles one GIF; optionally makes it fully visible and takes the first tick.
    private func start(
        _ driver: GIFPlaybackDriver, _ key: BlockKey, _ url: URL, host: RecordingGIFHost,
        visible: Bool = true, autoplay: Bool = true, loopCount: Int = 0
    ) async {
        driver.mediaDidMount(key, kind: .gif)
        driver.register(
            key: key, descriptor: descriptor(url, autoplay: autoplay, loopCount: loopCount),
            size: CGSize(width: 40, height: 40), scale: 1, host: host)
        await driver._testSettle()
        if visible { driver.mediaVisibilityDidChange(key, bucket: 10) }
        driver.tick()
        await driver._testSettle()
    }

    /// Moves the fake clock by `seconds`, ticks, and lets requested frames land.
    private func advance(_ driver: GIFPlaybackDriver, by seconds: TimeInterval) async {
        rig.time += seconds
        driver.tick()
        await driver._testSettle()
    }

    // MARK: - Tests

    func testFirstFrameIsShownAsAStillBeforeTheGIFIsVisible() async throws {
        let driver = makeDriver()
        let host = RecordingGIFHost()
        let k = key("a")
        await start(driver, k, try gif(frames: 5), host: host, visible: false)
        XCTAssertEqual(host.shown.count, 1, "frame 0 is painted once prepared, even off screen")
        XCTAssertEqual(driver._testShownIndex(k), 0)
        XCTAssertFalse(driver._testIsPlaying(k), "bucket 0 does not play")
        await advance(driver, by: 0.5)
        XCTAssertEqual(driver._testShownIndex(k), 0)
    }

    func testVisibleGIFAdvancesByItsDelays() async throws {
        let driver = makeDriver()
        let host = RecordingGIFHost()
        let k = key("a")
        await start(driver, k, try gif(frames: 5), host: host)
        XCTAssertTrue(driver._testIsPlaying(k))
        await advance(driver, by: 0.05)
        XCTAssertEqual(driver._testShownIndex(k), 0, "half of frame 0's 0.1 s")
        await advance(driver, by: 0.06)
        XCTAssertEqual(driver._testShownIndex(k), 1)
        await advance(driver, by: 0.1)
        XCTAssertEqual(driver._testShownIndex(k), 2)
        XCTAssertEqual(host.shown.count, 3, "one host call per frame change")
    }

    func testLateTickSkipsToTheFrameRealTimeAsksFor() async throws {
        let driver = makeDriver()
        let host = RecordingGIFHost()
        let k = key("a")
        await start(driver, k, try gif(frames: 10), host: host)
        await advance(driver, by: 0.25)
        XCTAssertEqual(driver._testShownIndex(k), 2, "0.25 s lands on frame 2; frame 1 is skipped")
        XCTAssertEqual(host.shown.count, 2, "frame 1 was never shown")
    }

    func testMissingFrameHoldsTheShownFrameAndStopsTime() async throws {
        let driver = makeDriver()
        let host = RecordingGIFHost()
        let k = key("a")
        await start(driver, k, try gif(frames: 10), host: host)
        // Frame 6 is past the main-side lookahead (1, 2), so it is not here yet.
        rig.time += 0.65
        driver.tick()
        XCTAssertEqual(driver._testShownIndex(k), 0, "held: never blank, never a wrong frame")
        XCTAssertEqual(host.shown.count, 1)
        await driver._testSettle()
        XCTAssertEqual(driver._testShownIndex(k), 6, "shown as soon as it lands")
        await advance(driver, by: 0.05)
        XCTAssertEqual(driver._testShownIndex(k), 6, "time stopped while waiting: no catch-up jump")
    }

    func testBucketZeroPausesAndResumeContinuesFromTheSameFrame() async throws {
        let driver = makeDriver()
        let host = RecordingGIFHost()
        let k = key("a")
        await start(driver, k, try gif(frames: 5), host: host)
        await advance(driver, by: 0.11)
        XCTAssertEqual(driver._testShownIndex(k), 1)
        driver.mediaVisibilityDidChange(k, bucket: 0)
        XCTAssertFalse(driver._testWantsTicks(), "no GIF plays, so the link would stop")
        await advance(driver, by: 5)
        XCTAssertEqual(driver._testShownIndex(k), 1, "paused while off screen")
        driver.mediaVisibilityDidChange(k, bucket: 6)
        driver.tick()
        await advance(driver, by: 0.11)
        XCTAssertEqual(driver._testShownIndex(k), 2, "resumes from frame 1, ignoring the time spent paused")
    }

    func testBackgroundPausesAndForegroundResumes() async throws {
        let driver = makeDriver()
        let host = RecordingGIFHost()
        let k = key("a")
        await start(driver, k, try gif(frames: 5), host: host)
        driver.mediaAppDidEnterBackground()
        XCTAssertFalse(driver._testIsPlaying(k))
        await advance(driver, by: 3)
        XCTAssertEqual(driver._testShownIndex(k), 0)
        driver.mediaAppWillEnterForeground()
        XCTAssertTrue(driver._testIsPlaying(k))
        driver.tick()
        await advance(driver, by: 0.11)
        XCTAssertEqual(driver._testShownIndex(k), 1)
    }

    func testAutoplayOffHoldsFrameZero() async throws {
        let driver = makeDriver()
        let host = RecordingGIFHost()
        let k = key("a")
        await start(driver, k, try gif(frames: 5), host: host, autoplay: false)
        XCTAssertFalse(driver._testIsPlaying(k))
        await advance(driver, by: 0.5)
        XCTAssertEqual(driver._testShownIndex(k), 0)
        XCTAssertEqual(host.shown.count, 1)
    }

    func testLoopCountStopsOnTheLastFrame() async throws {
        let driver = makeDriver()
        let host = RecordingGIFHost()
        let k = key("a")
        await start(driver, k, try gif(frames: 3), host: host, loopCount: 1)
        for _ in 0..<6 { await advance(driver, by: 0.1) }
        XCTAssertEqual(driver._testShownIndex(k), 2, "one play ends on the last frame")
        XCTAssertFalse(driver._testIsPlaying(k), "finished GIFs stop asking for ticks")
    }

    func testReduceMotionFreezesOnFrameZeroAndFollowsTheNotification() async throws {
        let driver = makeDriver()
        let host = RecordingGIFHost()
        let k = key("a")
        await start(driver, k, try gif(frames: 5), host: host)
        await advance(driver, by: 0.21)
        XCTAssertEqual(driver._testShownIndex(k), 2)

        rig.reduceMotion = true
        center.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        await driver._testSettle()
        XCTAssertEqual(driver._testShownIndex(k), 0, "Reduce Motion shows the first frame")
        XCTAssertFalse(driver._testIsPlaying(k))
        await advance(driver, by: 0.5)
        XCTAssertEqual(driver._testShownIndex(k), 0)

        rig.reduceMotion = false
        center.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        XCTAssertTrue(driver._testIsPlaying(k))
        driver.tick()
        await advance(driver, by: 0.11)
        XCTAssertEqual(driver._testShownIndex(k), 1, "plays again from the top")
    }

    func testSingleFrameGIFIsAStill() async throws {
        let driver = makeDriver()
        let host = RecordingGIFHost()
        let k = key("a")
        await start(driver, k, try gif(frames: 1), host: host)
        XCTAssertEqual(host.shown.count, 1)
        XCTAssertFalse(driver._testIsPlaying(k))
    }

    func testOneDisplayLinkServesEveryGIF() async throws {
        let driver = makeDriver(displayLink: true)
        let url = try gif(frames: 4)
        let hosts = (0..<4).map { _ in RecordingGIFHost() }
        for (i, host) in hosts.enumerated() { await start(driver, key("g\(i)"), url, host: host) }
        let link = try XCTUnwrap(driver._testLink(), "playing GIFs start the link")
        XCTAssertTrue(link.isRunning)
        for i in 0..<4 { driver.mediaVisibilityDidChange(key("g\(i)"), bucket: 10) }
        XCTAssertTrue(driver._testLink() === link, "still the same single link for four GIFs")
        for i in 0..<4 { driver.mediaVisibilityDidChange(key("g\(i)"), bucket: 0) }
        XCTAssertFalse(link.isRunning, "nothing plays, so the link pauses")
    }

    func testUnmountReleasesTheActorPlayer() async throws {
        let driver = makeDriver()
        let host = RecordingGIFHost()
        let k = key("a")
        let url = try gif(frames: 5)
        await start(driver, k, url, host: host)
        let hadBytes = await driver.gifActor._testHasBytes(for: url)
        XCTAssertTrue(hadBytes)
        driver.unregister(key: k)
        driver.mediaDidUnmount(k)
        await driver._testSettle()
        let resident = await driver.gifActor._testResidentIndices(for: k)
        let hasBytes = await driver.gifActor._testHasBytes(for: url)
        XCTAssertEqual(resident, [])
        XCTAssertFalse(hasBytes, "last player gone, bytes freed")
        XCTAssertFalse(driver._testWantsTicks())
    }

    func testRemountRightAfterUnmountKeepsTheNewPlayer() async throws {
        let driver = makeDriver()
        let host = RecordingGIFHost()
        let k = key("a")
        let url = try gif(frames: 5)
        await start(driver, k, url, host: host)
        // Unmount and remount in one frame: the release must not land after the new prepare.
        driver.mediaDidUnmount(k)
        let second = RecordingGIFHost()
        await start(driver, k, url, host: second)
        XCTAssertEqual(second.shown.count, 1)
        XCTAssertTrue(driver._testIsPlaying(k))
        await advance(driver, by: 0.11)
        XCTAssertEqual(driver._testShownIndex(k), 1)
    }

    func testMemoryWarningKeepsOnlyTheShownFrame() async throws {
        let driver = makeDriver()
        let host = RecordingGIFHost()
        let k = key("a")
        await start(driver, k, try gif(frames: 6), host: host)
        XCTAssertGreaterThan(driver._testMainFrameCount(k), 1)
        driver.mediaDidReceiveMemoryWarning()
        XCTAssertEqual(driver._testMainFrameCount(k), 1)
        XCTAssertEqual(driver._testShownIndex(k), 0, "the frame on screen stays")
    }
}
#endif
