// VideoControllerHandOffTests.swift

import AVFoundation
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

/// A zoom from a grid into a vertical feed moves the playing video's player between the two
/// cells instead of starting a second one; the covered grid pauses and yields its players.
@MainActor
final class VideoControllerHandOffTests: XCTestCase {
    private var fixture: URL!

    override func setUp() async throws {
        fixture = try await VideoSpikeSupport.makeFixture(name: "handoff", frames: 60)
    }

    /// Registers a video of post `item` at fragment `index` (a grid cell or a feed cell).
    @discardableResult
    private func register(_ rig: VideoRig, item: String, index: Int, bucket: Int) -> BlockKey {
        let key = BlockKey(itemID: item, index: index)
        let host = RecordingHost()
        rig.hosts[key] = host
        rig.controller.register(key: key, descriptor: rig.descriptor(url: fixture),
                                pixelSize: CGSize(width: 320, height: 180), host: host)
        rig.controller.mediaDidMount(key, kind: .video)
        rig.controller.mediaVisibilityDidChange(key, bucket: bucket)
        return key
    }

    func testHandOffMovesThePlayerWithoutANewSlot() async throws {
        let rig = VideoRig()
        let grid = register(rig, item: "42", index: 0, bucket: 10)
        await rig.settleAndCommit()
        let player = try XCTUnwrap(rig.controller._player(for: grid))
        XCTAssertTrue(rig.controller._isPlaying(grid))
        let feed = register(rig, item: "42", index: 1, bucket: 10)

        rig.controller.handOff(from: grid, toItem: AnyHashable("42"))

        XCTAssertTrue(rig.controller._player(for: feed) === player, "The same AVPlayer must move, not a new one")
        XCTAssertFalse(rig.controller._isAttached(grid))
        XCTAssertEqual(rig.controller._poolSize, 1, "No extra slot")
        XCTAssertEqual(rig.hosts[grid]?.removeCount, 1)
        XCTAssertEqual(rig.hosts[feed]?.installCount, 1)
        rig.controller.commit()
        XCTAssertTrue(rig.controller._isPlaying(feed), "The moved player keeps playing in the new cell")
    }

    func testHandOffWaitsForTheTargetToRegister() async throws {
        let rig = VideoRig()
        let grid = register(rig, item: "42", index: 0, bucket: 10)
        await rig.settleAndCommit()
        let player = try XCTUnwrap(rig.controller._player(for: grid))

        rig.controller.handOff(from: grid, toItem: AnyHashable("42"))
        XCTAssertTrue(rig.controller._player(for: grid) === player, "Nothing to move into yet")

        let feed = register(rig, item: "42", index: 1, bucket: 10)
        XCTAssertTrue(rig.controller._player(for: feed) === player, "The move completes when the target registers")
        XCTAssertFalse(rig.controller._isAttached(grid))
    }

    func testCancelledHandOffDoesNotMoveLater() async throws {
        let rig = VideoRig()
        let grid = register(rig, item: "42", index: 0, bucket: 10)
        await rig.settleAndCommit()
        rig.controller.handOff(from: grid, toItem: AnyHashable("42"))
        rig.controller.cancelHandOff()

        let feed = register(rig, item: "42", index: 1, bucket: 10)
        XCTAssertTrue(rig.controller._isAttached(grid))
        XCTAssertFalse(rig.controller._isAttached(feed))
    }

    func testOtherItemsDoNotTakeAWaitingMove() async throws {
        let rig = VideoRig()
        let grid = register(rig, item: "42", index: 0, bucket: 10)
        await rig.settleAndCommit()
        rig.controller.handOff(from: grid, toItem: AnyHashable("42"))

        let other = register(rig, item: "43", index: 1, bucket: 10)
        XCTAssertTrue(rig.controller._isAttached(grid))
        XCTAssertFalse(rig.controller._isAttached(other))
    }

    /// A covered grid pauses, gets no new player, and resumes on the same player when uncovered.
    func testCoveredVideosPauseYieldAndResume() async throws {
        let rig = VideoRig()
        let playing = register(rig, item: "43", index: 0, bucket: 10)
        await rig.settleAndCommit()
        let player = try XCTUnwrap(rig.controller._player(for: playing))
        let idle = register(rig, item: "44", index: 0, bucket: 10)

        rig.controller.setCovered([playing, idle])
        await rig.settleAndCommit()
        XCTAssertFalse(rig.controller._isPlaying(playing), "A covered video pauses")
        XCTAssertFalse(rig.controller._isAttached(idle), "A covered video gets no player")

        rig.controller.setCovered([])
        rig.controller.commit()
        XCTAssertTrue(rig.controller._player(for: playing) === player, "It kept its player while covered")
        XCTAssertTrue(rig.controller._isPlaying(playing), "It plays again once uncovered")
    }
}
