// VideoControllerPolicyTests.swift

import AVFoundation
import UIKit
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class VideoControllerPolicyTests: XCTestCase {
    private var fixture: URL!

    override func setUp() async throws {
        fixture = try await VideoSpikeSupport.makeFixture(name: "policy", frames: 60)
    }

    func testDwellGateDelaysAttach() async {
        let rig = VideoRig()
        let key = rig.mount(0, url: fixture, bucket: 5)
        rig.controller.commit()
        await rig.controller._settleFetches()
        rig.advance(0.10)
        rig.controller.commit()
        XCTAssertFalse(rig.controller._isAttached(key), "attached before the 150 ms dwell passed")
        rig.advance(0.06)
        rig.controller.commit()
        XCTAssertTrue(rig.controller._isAttached(key), "not attached after the dwell passed")
    }

    func testDwellRestartsWhenVisibilityDipsBelowAttachThreshold() async {
        let rig = VideoRig()
        let key = rig.mount(0, url: fixture, bucket: 5)
        rig.controller.commit()
        await rig.controller._settleFetches()
        rig.advance(0.12)
        rig.setBucket(0, 1)
        rig.advance(0.01)
        rig.setBucket(0, 5)
        rig.advance(0.10)
        rig.controller.commit()
        XCTAssertFalse(rig.controller._isAttached(key), "dwell was not restarted after dropping below 0.2")
    }

    func testAtMostOneAttachPerCommit() async {
        let rig = VideoRig(maxAttached: 3)
        for i in 0..<3 { rig.mount(i, url: fixture, bucket: 5) }
        await rig.settleAndCommit()
        XCTAssertEqual(rig.controller._attachedKeys.count, 1)
        rig.controller.commit()
        XCTAssertEqual(rig.controller._attachedKeys.count, 2)
        rig.controller.commit()
        XCTAssertEqual(rig.controller._attachedKeys.count, 3)
    }

    func testPlayPauseHysteresis() async {
        let rig = VideoRig()
        let key = rig.mount(0, url: fixture, bucket: 5, threshold: 0.6)
        await rig.settleAndCommit()
        XCTAssertTrue(rig.controller._isAttached(key))
        XCTAssertFalse(rig.controller._isPlaying(key), "played below the threshold")
        rig.setBucket(0, 6)
        rig.controller.commit()
        XCTAssertTrue(rig.controller._isPlaying(key), "did not play at the threshold")
        rig.setBucket(0, 5)
        rig.controller.commit()
        XCTAssertTrue(rig.controller._isPlaying(key), "paused inside the hysteresis band")
        rig.setBucket(0, 4)
        rig.controller.commit()
        XCTAssertFalse(rig.controller._isPlaying(key), "kept playing below threshold - 0.15")
        rig.setBucket(0, 5)
        rig.controller.commit()
        XCTAssertFalse(rig.controller._isPlaying(key), "resumed below the play threshold")
    }

    func testNilThresholdNeverAutoplays() async {
        let rig = VideoRig()
        let key = rig.mount(0, url: fixture, bucket: 10, threshold: nil)
        await rig.settleAndCommit()
        XCTAssertTrue(rig.controller._isAttached(key))
        XCTAssertFalse(rig.controller._isPlaying(key))
    }

    func testAutoplayDisabledBySignalsAttachesButDoesNotPlay() async {
        let rig = VideoRig()
        rig.setAutoplay(false)
        let key = rig.mount(0, url: fixture, bucket: 10)
        await rig.settleAndCommit()
        XCTAssertTrue(rig.controller._isAttached(key))
        XCTAssertFalse(rig.controller._isPlaying(key), "played although autoplay is disabled")
        rig.setAutoplay(true)
        rig.controller.commit()
        XCTAssertTrue(rig.controller._isPlaying(key), "did not start once autoplay was allowed")
        rig.setAutoplay(false)
        rig.controller.commit()
        XCTAssertFalse(rig.controller._isPlaying(key), "kept playing after autoplay was disabled")
    }

    func testAudioPolicyAppliedOnceOffMainWhenFirstVideoRegisters() async {
        let rig = VideoRig(maxAttached: 2, policy: .ambientMixWithOthers)
        rig.drainAudio()
        XCTAssertTrue(rig.audio.applied.isEmpty, "policy applied before any video registered")
        rig.mount(0, url: fixture, bucket: 5)
        rig.mount(1, url: fixture, bucket: 5)
        await rig.settleAndCommit()
        rig.controller.commit()
        rig.drainAudio()
        XCTAssertEqual(rig.controller._attachedKeys.count, 2)
        XCTAssertEqual(rig.audio.applied, [.ambientMixWithOthers], "policy must be applied exactly once")
        XCTAssertEqual(rig.audio.appliedOnMain, [false], "AVAudioSession must never be touched on main")
    }

    func testAttachConfiguresPlayerAndLayer() async {
        let rig = VideoRig()
        let key = rig.mount(0, url: fixture, bucket: 5, cornerRadius: 12)
        await rig.settleAndCommit()
        let player = rig.controller._player(for: key)
        XCTAssertEqual(player?.isMuted, true)
        XCTAssertEqual(player?.currentItem?.preferredMaximumResolution, CGSize(width: 320, height: 180))
        let layer = rig.hosts[key]?.container.sublayers?.first as? AVPlayerLayer
        XCTAssertEqual(layer?.cornerRadius, 12)
        XCTAssertEqual(layer?.masksToBounds, true)
        XCTAssertTrue(layer?.player === player)
        XCTAssertEqual(layer?.actions?["bounds"] as? NSNull, NSNull(), "layer actions must be disabled")
    }

    func testUnplayableAssetMarksEntryFailedAndNeverAttaches() async {
        let rig = VideoRig()
        let bad = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).mp4")
        let key = rig.mount(0, url: bad, bucket: 8)
        await rig.settleAndCommit()
        XCTAssertTrue(rig.controller._hasFailed(key))
        XCTAssertFalse(rig.controller._isAttached(key))
    }

    func testReadyForDisplayReachesHost() async {
        let rig = VideoRig()
        let key = rig.mount(0, url: fixture, bucket: 10)
        await rig.settleAndCommit()
        let host = rig.hosts[key]!
        // AVPlayerLayer only becomes ready once it is in a visible window.
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        window.layer.addSublayer(host.container)
        window.isHidden = false
        let ready = expectation(description: "first frame ready")
        host.onReady = { ready.fulfill() }
        await fulfillment(of: [ready], timeout: 10)
        XCTAssertGreaterThan(host.readyCount, 0, "host never told the first frame is ready")
    }
}
