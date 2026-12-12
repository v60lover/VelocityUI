// MediaLifecycleObserverTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
import os
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class MediaLifecycleObserverTests: XCTestCase {

    private final class Counter: Sendable {
        private let state = OSAllocatedUnfairLock(initialState: [MediaEvictionTarget: Int]())
        let fulfilled: XCTestExpectation?
        init(fulfilled: XCTestExpectation? = nil) { self.fulfilled = fulfilled }
        func record(_ target: MediaEvictionTarget) {
            state.withLock { $0[target, default: 0] += 1 }
            fulfilled?.fulfill()
        }
        func count(_ target: MediaEvictionTarget) -> Int { state.withLock { $0[target] ?? 0 } }
    }

    private func makeEnvironment(
        center: NotificationCenter, sink: RecordingMediaSink, counter: Counter
    ) -> RenderEnvironment {
        let dc = DimensionCache()
        let videoPrep = VideoPreparationActor()
        return RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(dimensionCache: dc), gifActor: GIFActor(),
            videoController: VideoController(videoPreparation: videoPrep),
            videoPreparation: videoPrep, bitmapCache: BitmapCache(),
            mediaVisibilitySink: sink, notificationCenter: center,
            evictionObserver: { counter.record($0) })
    }

    func testMemoryWarningEvictsEachCollaboratorOnceAndOnlyForItsOwnEnvironment() async {
        let centerA = NotificationCenter(), centerB = NotificationCenter()
        let done = expectation(description: "four evictions")
        done.expectedFulfillmentCount = 4
        done.assertForOverFulfill = true
        let countA = Counter(fulfilled: done), countB = Counter()
        let sinkA = RecordingMediaSink(), sinkB = RecordingMediaSink()
        let envA = makeEnvironment(center: centerA, sink: sinkA, counter: countA)
        let envB = makeEnvironment(center: centerB, sink: sinkB, counter: countB)

        centerA.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        await fulfillment(of: [done], timeout: 10)

        for target in [MediaEvictionTarget.gifActor, .videoPreparation, .imageActor, .bitmapCache] {
            XCTAssertEqual(countA.count(target), 1, "\(target) evicted once")
            XCTAssertEqual(countB.count(target), 0, "other environment untouched: \(target)")
        }
        XCTAssertEqual(sinkA.memoryWarningCount, 1)
        XCTAssertEqual(sinkB.memoryWarningCount, 0)
        withExtendedLifetime((envA, envB)) {}
    }

    func testBackgroundAndForegroundReachTheSink() {
        let center = NotificationCenter()
        let sink = RecordingMediaSink()
        let env = makeEnvironment(center: center, sink: sink, counter: Counter())
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(sink.backgroundCount, 1)
        center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        XCTAssertEqual(sink.foregroundCount, 1)
        withExtendedLifetime(env) {}
    }

    func testObserverIsRemovedWhenEnvironmentDeinits() {
        let center = NotificationCenter()
        let sink = RecordingMediaSink()
        weak var weakEnv: RenderEnvironment?
        do {
            let env = makeEnvironment(center: center, sink: sink, counter: Counter())
            weakEnv = env
            center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
            XCTAssertEqual(sink.backgroundCount, 1)
        }
        XCTAssertNil(weakEnv, "environment is released")
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(sink.backgroundCount, 1, "no delivery after deinit")
    }

    func testDefaultSinkFansOutToVideoThenGIFThenLiveLayers() throws {
        let dc = DimensionCache()
        let videoPrep = VideoPreparationActor()
        let controller = VideoController(videoPreparation: videoPrep)
        let env = RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(dimensionCache: dc), gifActor: GIFActor(),
            videoController: controller, videoPreparation: videoPrep, bitmapCache: BitmapCache(),
            notificationCenter: NotificationCenter())
        let fanOut = try XCTUnwrap(env.mediaVisibilitySink as? MediaSinkFanOut)
        XCTAssertEqual(fanOut.receivers.count, 3)
        XCTAssertTrue(fanOut.receivers[0] === controller)
        XCTAssertTrue(fanOut.receivers[1] === env.gifPlayback)
        XCTAssertTrue(fanOut.receivers[2] === env.liveLayers)
        XCTAssertTrue(env.gifPlayback.gifActor === env.gifActor)
    }
}
#endif
