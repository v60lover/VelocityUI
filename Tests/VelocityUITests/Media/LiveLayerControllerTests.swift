// LiveLayerControllerTests.swift

#if canImport(UIKit)
import XCTest
import QuartzCore
@_spi(Diagnostics) @testable import VelocityUI

/// Counts how many times the controller built a layer tree.
private final class BuildCounter: @unchecked Sendable {
    nonisolated(unsafe) var builds = 0
}

private struct Burst: LiveLayerContent {
    let counter: BuildCounter
    var duration: TimeInterval { 1.5 }
    static func == (a: Burst, b: Burst) -> Bool { a.counter === b.counter }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(counter)) }
    @MainActor func makeLayer(size: CGSize) -> CALayer {
        counter.builds += 1
        return CALayer()
    }
    func poster(progress: Double, size: CGSize, scale: CGFloat) -> CGImage? { nil }
}

@MainActor
private final class FakeHost: LiveSurfaceHost {
    let container = CALayer()
    var installed: [CALayer] = []
    var detached: [CALayer] = []
    func installLiveLayer(_ layer: CALayer) {
        installed.append(layer)
        container.addSublayer(layer)
    }
    func detachLiveLayer(_ layer: CALayer) {
        detached.append(layer)
        layer.isHidden = true
    }
    var showsLive: Bool { installed.count > detached.count }
}

@MainActor
final class LiveLayerControllerTests: XCTestCase {
    private var time: TimeInterval = 100
    private let counter = BuildCounter()
    /// The controller holds hosts weakly, as cells own them; keep test hosts alive here.
    private var hosts: [FakeHost] = []

    private func newHost() -> FakeHost {
        let host = FakeHost()
        hosts.append(host)
        return host
    }

    private func makeController(maxLive: Int = 6) -> LiveLayerController {
        LiveLayerController(maxLive: maxLive, store: LiveLayerStore(), now: { [unowned self] in self.time }, usesDisplayLink: false)
    }

    private func key(_ item: String) -> BlockKey { BlockKey(itemID: item, index: 1) }

    private func descriptor(_ playback: LivePlayback, trigger: Int = 0) -> LiveLayerDescriptor {
        LiveLayerNode(Burst(counter: counter), size: CGSize(width: 48, height: 48), playback: playback, trigger: trigger).descriptor
    }

    /// Mount, register and make visible, the order the scroll container uses.
    private func show(_ c: LiveLayerController, _ k: BlockKey, _ d: LiveLayerDescriptor, host: FakeHost, bucket: Int = 10) {
        c.mediaDidMount(k, kind: .live)
        c.register(key: k, descriptor: d, host: host)
        c.mediaVisibilityDidChange(k, bucket: bucket)
    }

    func testScrollPathCallsNeverBuildALayer() {
        let c = makeController()
        let host = FakeHost()
        show(c, key("a"), descriptor(.loop), host: host)
        c.register(key: key("a"), descriptor: descriptor(.loop), host: host)
        c.mediaVisibilityDidChange(key("a"), bucket: 5)
        XCTAssertEqual(counter.builds, 0, "only commit() may build layers")
        c.commit()
        XCTAssertEqual(counter.builds, 1)
    }

    func testOnceDoesNotPlayOnFirstSightButPlaysOnATriggerChange() {
        let c = makeController()
        let host = FakeHost()
        show(c, key("a"), descriptor(.once, trigger: 3), host: host)
        c.commit()
        XCTAssertTrue(c._liveKeys.isEmpty, "first appearance rests on the poster")

        c.register(key: key("a"), descriptor: descriptor(.once, trigger: 4), host: host)
        c.commit()
        XCTAssertEqual(c._liveKeys, [key("a")], "a tap plays")
        XCTAssertTrue(host.showsLive)
    }

    func testOnceEndsAfterItsDurationAndNeverReplaysAfterScrollBack() {
        let c = makeController()
        let host = FakeHost()
        show(c, key("a"), descriptor(.once, trigger: 3), host: host)
        c.register(key: key("a"), descriptor: descriptor(.once, trigger: 4), host: host)
        c.commit()
        time += 1.4
        c.commit()
        XCTAssertEqual(c._liveKeys, [key("a")], "still playing before the end")
        time += 0.2
        c.commit()
        XCTAssertTrue(c._liveKeys.isEmpty, "the final frame poster takes over")
        XCTAssertFalse(host.showsLive)

        // Scroll away (unmount, recycle) and back with the same trigger.
        c.unregister(key: key("a"))
        c.mediaDidUnmount(key("a"))
        let newCell = newHost()
        show(c, key("a"), descriptor(.once, trigger: 4), host: newCell)
        c.commit()
        XCTAssertTrue(c._liveKeys.isEmpty, "a played trigger never replays")
        XCTAssertEqual(counter.builds, 1)
    }

    func testLoopResumesByWallClockAfterScrollBack() throws {
        let c = makeController()
        show(c, key("s"), descriptor(.loop), host: newHost())
        c.commit()
        XCTAssertEqual(try XCTUnwrap(c._layer(for: key("s"))).timeOffset, 0)

        c.mediaDidUnmount(key("s"))
        time += 2.7
        show(c, key("s"), descriptor(.loop), host: newHost())
        c.commit()
        // 2.7 s later in a 1.5 s cycle: phase 1.2.
        XCTAssertEqual(try XCTUnwrap(c._layer(for: key("s"))).timeOffset, 1.2, accuracy: 1e-9)
    }

    func testAtMostOneMountPerCommit() {
        let c = makeController()
        for item in ["a", "b", "c"] { show(c, key(item), descriptor(.loop), host: newHost()) }
        c.commit()
        XCTAssertEqual(c._liveKeys.count, 1)
        c.commit()
        XCTAssertEqual(c._liveKeys.count, 2)
        c.commit()
        XCTAssertEqual(c._liveKeys.count, 3)
    }

    func testCapLimitsLiveLayersAndPrefersTheMostVisible() {
        let c = makeController(maxLive: 2)
        show(c, key("low"), descriptor(.loop), host: newHost(), bucket: 2)
        show(c, key("mid"), descriptor(.loop), host: newHost(), bucket: 6)
        show(c, key("top"), descriptor(.loop), host: newHost(), bucket: 9)
        for _ in 0..<5 { c.commit() }
        XCTAssertEqual(c._liveKeys, [key("top"), key("mid")])
    }

    func testATapPlayEvictsTheLeastVisibleLoopWhenFull() {
        let c = makeController(maxLive: 2)
        show(c, key("loopA"), descriptor(.loop), host: newHost(), bucket: 3)
        show(c, key("loopB"), descriptor(.loop), host: newHost(), bucket: 8)
        let tapHost = FakeHost()
        show(c, key("tap"), descriptor(.once, trigger: 0), host: tapHost, bucket: 5)
        for _ in 0..<3 { c.commit() }
        XCTAssertEqual(c._liveKeys, [key("loopA"), key("loopB")])

        c.register(key: key("tap"), descriptor: descriptor(.once, trigger: 1), host: tapHost)
        c.commit()
        XCTAssertEqual(c._liveKeys, [key("loopB"), key("tap")])
    }

    func testDetachIsImmediateButRemovalIsOnePerCommit() {
        let c = makeController()
        let hosts = (0..<3).map { _ in newHost() }
        for (i, host) in hosts.enumerated() { show(c, key("\(i)"), descriptor(.loop), host: host) }
        for _ in 0..<3 { c.commit() }
        let layers = hosts.compactMap(\.installed.first)
        XCTAssertEqual(layers.count, 3)

        c.mediaAppDidEnterBackground()
        XCTAssertTrue(layers.allSatisfy(\.isHidden), "every live layer is hidden at once")
        XCTAssertEqual(c._pendingTeardowns, 3)
        c.commit()
        XCTAssertEqual(layers.filter { $0.superlayer == nil }.count, 1, "one removal per commit")
        c.commit()
        c.commit()
        XCTAssertEqual(layers.filter { $0.superlayer == nil }.count, 3)
    }

    func testBackgroundBlocksMountsUntilForeground() {
        let c = makeController()
        show(c, key("a"), descriptor(.loop), host: newHost())
        c.mediaAppDidEnterBackground()
        c.commit()
        XCTAssertTrue(c._liveKeys.isEmpty)
        c.mediaAppWillEnterForeground()
        c.commit()
        XCTAssertEqual(c._liveKeys, [key("a")])
    }

    func testScrollingOutOfViewReleasesTheLayer() {
        let c = makeController()
        let host = FakeHost()
        show(c, key("a"), descriptor(.loop), host: host)
        c.commit()
        c.mediaVisibilityDidChange(key("a"), bucket: 0)
        c.commit()
        XCTAssertTrue(c._liveKeys.isEmpty)
        XCTAssertFalse(host.showsLive)
    }

    func testUnregisterShowsThePosterRightAway() {
        let c = makeController()
        let host = FakeHost()
        show(c, key("a"), descriptor(.loop), host: host)
        c.commit()
        c.unregister(key: key("a"))
        XCTAssertFalse(host.showsLive, "a recycled cell must not keep the old item's animation")
    }
}
#endif
