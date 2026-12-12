// VideoControllerWiringTests.swift

#if canImport(UIKit)
import AVFoundation
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

/// Controller behaviour added for the cell wiring: drag gating, item failure, re-register.
@MainActor
final class VideoControllerWiringTests: XCTestCase {
    private var fixture: URL!

    override func setUp() async throws {
        fixture = try await VideoSpikeSupport.makeFixture(name: "wiring", frames: 60)
    }

    func testDragBlocksNewPlaybackStartsAndEndResumes() async {
        let rig = VideoRig()
        let key = rig.mount(0, url: fixture, bucket: 10)
        rig.controller.interactionDidBegin()
        await rig.settleAndCommit()
        XCTAssertTrue(rig.controller._isAttached(key), "attach is still allowed during a drag")
        XCTAssertFalse(rig.controller._isPlaying(key), "no new playback while a shelf is dragged")
        rig.controller.interactionDidEnd()
        rig.controller.commit()
        XCTAssertTrue(rig.controller._isPlaying(key))
    }

    func testPlayingVideoKeepsPlayingDuringDrag() async {
        let rig = VideoRig()
        let key = rig.mount(0, url: fixture, bucket: 10)
        await rig.settleAndCommit()
        XCTAssertTrue(rig.controller._isPlaying(key))
        rig.controller.interactionDidBegin()
        rig.controller.commit()
        XCTAssertTrue(rig.controller._isPlaying(key))
    }

    func testOverlappingDragsNeedBothToEnd() async {
        let rig = VideoRig()
        let key = rig.mount(0, url: fixture, bucket: 10)
        rig.controller.interactionDidBegin()
        rig.controller.interactionDidBegin()
        await rig.settleAndCommit()
        rig.controller.interactionDidEnd()
        rig.controller.commit()
        XCTAssertFalse(rig.controller._isPlaying(key))
        rig.controller.interactionDidEnd()
        rig.controller.commit()
        XCTAssertTrue(rig.controller._isPlaying(key))
        rig.controller.interactionDidEnd()
        XCTAssertFalse(rig.controller.isInteractionActive, "unbalanced end never goes negative")
    }

    func testFailedItemFreesSlotAndKeepsPoster() async {
        let rig = VideoRig(maxAttached: 1)
        let key = VideoRig.key(0)
        let host = VideoCellHost(container: CALayer(), descriptor: rig.descriptor(url: fixture))
        host.update(descriptor: host.descriptor, size: CGSize(width: 160, height: 90))
        host.setPoster(CGContext(
            data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage())
        rig.controller.register(
            key: key, descriptor: host.descriptor, pixelSize: CGSize(width: 320, height: 180), host: host)
        rig.controller.mediaDidMount(key, kind: .video)
        rig.controller.mediaVisibilityDidChange(key, bucket: 10)
        await rig.settleAndCommit()
        XCTAssertTrue(rig.controller._isAttached(key))
        XCTAssertNotNil(host.playerLayer)

        rig.controller._failCurrentItem(for: key)
        XCTAssertFalse(rig.controller._isAttached(key))
        XCTAssertTrue(rig.controller._hasFailed(key))
        XCTAssertNil(host.playerLayer)
        XCTAssertEqual(host.posterLayer.opacity, 1)
        XCTAssertNotNil(host.posterLayer.contents)

        // The slot is free again: another video can take the only player.
        let other = rig.mount(1, url: fixture, bucket: 10)
        await rig.settleAndCommit()
        XCTAssertTrue(rig.controller._isAttached(other))
        rig.controller.commit()
        XCTAssertFalse(rig.controller._isAttached(key), "a failed video is not retried")
    }

    func testReRegisterSameURLKeepsPlayerAndAppliesMute() async {
        let rig = VideoRig()
        let key = rig.mount(0, url: fixture, bucket: 10, muted: true)
        await rig.settleAndCommit()
        let player = rig.controller._player(for: key)
        XCTAssertNotNil(player)
        let host = rig.hosts[key]!
        rig.controller.register(
            key: key, descriptor: rig.descriptor(url: fixture, muted: false),
            pixelSize: CGSize(width: 320, height: 180), host: host)
        XCTAssertTrue(rig.controller._player(for: key) === player, "an appearance change must not restart playback")
        XCTAssertEqual(player?.isMuted, false)
    }

    func testUnregisterDetachesButKeepsVisibilityForReRegister() async {
        let rig = VideoRig()
        let key = rig.mount(0, url: fixture, bucket: 10)
        let host = rig.hosts[key]!
        await rig.settleAndCommit()
        XCTAssertTrue(rig.controller._isAttached(key))
        rig.controller.unregister(key: key)
        XCTAssertFalse(rig.controller._isAttached(key))
        XCTAssertFalse(rig.controller._isRegistered(key))
        XCTAssertEqual(host.removeCount, 1)
        rig.controller.register(
            key: key, descriptor: rig.descriptor(url: fixture), pixelSize: CGSize(width: 320, height: 180), host: host)
        await rig.settleAndCommit()
        XCTAssertTrue(rig.controller._isAttached(key), "bucket survived the unregister")
        rig.controller.mediaDidUnmount(key)
        XCTAssertFalse(rig.controller._hasEntries, "sink unmount forgets the key")
    }
}
#endif
