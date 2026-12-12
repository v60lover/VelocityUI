// VideoControllerPoolTests.swift

import AVFoundation
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class VideoControllerPoolTests: XCTestCase {
    private var fixture: URL!

    override func setUp() async throws {
        fixture = try await VideoSpikeSupport.makeFixture(name: "pool", frames: 60)
    }

    private func attachAll(_ rig: VideoRig, count: Int) async {
        await rig.settleAndCommit()
        for _ in 1..<max(1, count) { rig.controller.commit() }
    }

    /// Lets the attach hold run out, then commits twice: a swap frees the slot first and attaches
    /// on the next commit (an unplayed victim has no frame to freeze, so it unbinds at once).
    private func swapPass(_ rig: VideoRig) {
        rig.advance(VideoPlaybackConfiguration().minAttachHold)
        rig.controller.commit()
        rig.controller.commit()
    }

    func testMaxAttachedClamp() {
        let prep = VideoPreparationActor()
        XCTAssertEqual(VideoController(videoPreparation: prep).maxAttached, 3)
        XCTAssertEqual(VideoController(videoPreparation: prep, maxAttached: 0).maxAttached, 1)
        XCTAssertEqual(VideoController(videoPreparation: prep, maxAttached: -4).maxAttached, 1)
        XCTAssertEqual(VideoController(videoPreparation: prep, maxAttached: 99).maxAttached, 8)
        XCTAssertEqual(VideoController(videoPreparation: prep, maxAttached: 5).maxPlaying, 5)
    }

    func testPoolNeverExceedsMaxAttached() async {
        let rig = VideoRig(maxAttached: 2)
        for i in 0..<4 { rig.mount(i, url: fixture, bucket: 5 + i) }
        await attachAll(rig, count: 6)
        XCTAssertEqual(rig.controller._attachedKeys.count, 2)
        XCTAssertEqual(rig.controller._poolSize, 2)
    }

    func testNewcomerMustBeatVictimByMargin() async {
        let rig = VideoRig(maxAttached: 2)
        let a = rig.mount(0, url: fixture, bucket: 6, threshold: nil)
        let b = rig.mount(1, url: fixture, bucket: 4, threshold: nil)
        await attachAll(rig, count: 2)
        XCTAssertEqual(rig.controller._attachedKeys, [a, b])
        let c = rig.mount(2, url: fixture, bucket: 4, threshold: nil)
        await attachAll(rig, count: 2)
        XCTAssertFalse(rig.controller._isAttached(c), "equal visibility must not swap")
        rig.setBucket(2, 5)
        swapPass(rig)
        XCTAssertTrue(rig.controller._isAttached(c), "newcomer 0.1 above the victim should swap in")
        XCTAssertFalse(rig.controller._isAttached(b), "lowest visibility should be evicted")
        XCTAssertTrue(rig.controller._isAttached(a))
    }

    func testEqualVisibilityEvictsOlderAttach() async {
        let rig = VideoRig(maxAttached: 2)
        let a = rig.mount(0, url: fixture, bucket: 5, threshold: nil)
        await rig.settleAndCommit()
        let b = rig.mount(1, url: fixture, bucket: 5, threshold: nil)
        await rig.settleAndCommit()
        XCTAssertEqual(rig.controller._attachedKeys, [a, b])
        let c = rig.mount(2, url: fixture, bucket: 8, threshold: nil)
        await rig.settleAndCommit()
        swapPass(rig)
        XCTAssertTrue(rig.controller._isAttached(c))
        XCTAssertFalse(rig.controller._isAttached(a), "older attach should go first on equal visibility")
        XCTAssertTrue(rig.controller._isAttached(b))
    }

    func testPlayingIsEvictedAfterPausedAtEqualVisibility() {
        let playingEntry = VideoEntry(key: VideoRig.key(1))
        let pausedEntry = VideoEntry(key: VideoRig.key(2))
        let slot = PlayerSlot()
        slot.isPlaying = true
        playingEntry.slot = slot
        pausedEntry.slot = PlayerSlot()
        for e in [playingEntry, pausedEntry] { e.bucket = 5; e.attachSeq = 3 }
        XCTAssertTrue(VideoController.evictionVictim([playingEntry, pausedEntry]) === pausedEntry)
    }

    func testFullTieBreaksByStableKeyOrderRegardlessOfInputOrder() {
        var entries = (0..<8).map { i -> VideoEntry in
            let e = VideoEntry(key: VideoRig.key(i))
            e.bucket = 4
            e.attachSeq = 7
            return e
        }
        for _ in 0..<30 {
            entries.shuffle()
            XCTAssertEqual(VideoController.evictionVictim(entries)?.key, VideoRig.key(0))
        }
    }

    func testReplaceCurrentItemReusesTheSamePlayer() async {
        let rig = VideoRig(maxAttached: 1)
        let a = rig.mount(0, url: fixture, bucket: 5, threshold: nil)
        await rig.settleAndCommit()
        let player = rig.controller._player(for: a)
        XCTAssertNotNil(player)
        let b = rig.mount(1, url: fixture, bucket: 9, threshold: nil)
        await rig.settleAndCommit()
        swapPass(rig)
        XCTAssertFalse(rig.controller._isAttached(a))
        XCTAssertTrue(rig.controller._player(for: b) === player, "pool must reuse the AVPlayer")
        XCTAssertEqual(rig.controller._poolSize, 1)
        XCTAssertEqual(rig.hosts[a]?.removeCount, 1)
    }

    func testFreshAttachIsHeldUntilMinAttachHold() async {
        let rig = VideoRig(maxAttached: 1)
        let a = rig.mount(0, url: fixture, bucket: 5, threshold: nil)
        await rig.settleAndCommit()
        let b = rig.mount(1, url: fixture, bucket: 9, threshold: nil)
        await rig.settleAndCommit()
        rig.controller.commit()
        XCTAssertTrue(rig.controller._isAttached(a), "a player must not be taken within minAttachHold")
        XCTAssertFalse(rig.controller._isAttached(b))
        swapPass(rig)
        XCTAssertTrue(rig.controller._isAttached(b), "after the hold the better candidate swaps in")
        XCTAssertFalse(rig.controller._isAttached(a))
    }

    func testEachAttachGetsAFreshPlayerLayer() async {
        let rig = VideoRig(maxAttached: 1)
        let a = rig.mount(0, url: fixture, bucket: 5, threshold: nil)
        await rig.settleAndCommit()
        let first = rig.hosts[a]?.container.sublayers?.compactMap { $0 as? AVPlayerLayer }.first
        XCTAssertNotNil(first)
        let b = rig.mount(1, url: fixture, bucket: 9, threshold: nil)
        await rig.settleAndCommit()
        swapPass(rig)
        let second = rig.hosts[b]?.container.sublayers?.compactMap { $0 as? AVPlayerLayer }.first
        XCTAssertNotNil(second)
        // A reused layer keeps isReadyForDisplay from the old item and hid the poster too early.
        XCTAssertFalse(first === second, "a reattached slot must not reuse the old AVPlayerLayer")
    }

    func testPausedPlayerKeepsPosterAndPlayingOneRevealsIt() async {
        let rig = VideoRig(maxAttached: 2)
        let paused = rig.mount(0, url: fixture, bucket: 9, threshold: nil)
        let playing = rig.mount(1, url: fixture, bucket: 9, loop: true)
        await attachAll(rig, count: 2)
        XCTAssertTrue(rig.controller._isAttached(paused))
        XCTAssertTrue(rig.controller._isPlaying(playing))
        let revealed = await spin { rig.hosts[playing]?.readyCount == 1 }
        XCTAssertTrue(revealed, "a playing video must hide its poster once frames flow")
        XCTAssertEqual(rig.hosts[paused]?.readyCount, 0, "a paused player must keep the poster up")
    }

    func testBucketJitterWithinSwapMarginDoesNotChurnAttachedPlayers() async {
        let rig = VideoRig(maxAttached: 3)
        for i in 0..<5 { rig.mount(i, url: fixture, bucket: [10, 9, 8, 7, 6][i], threshold: nil) }
        await rig.settleAndCommit()
        for _ in 0..<5 { rig.controller.commit() }
        let attached = rig.controller._attachedKeys
        XCTAssertEqual(attached.count, 3)
        let installs = rig.hosts.values.map(\.installCount).reduce(0, +)
        let removes = rig.hosts.values.map(\.removeCount).reduce(0, +)
        // A drag pass: cards shift by a bucket, nobody beats a victim by the 0.1 margin.
        for (i, bucket) in [9, 10, 8, 8, 5].enumerated() { rig.setBucket(i, bucket) }
        for _ in 0..<5 { rig.advance(0.2); rig.controller.commit() }
        XCTAssertEqual(rig.controller._attachedKeys, attached)
        XCTAssertEqual(rig.hosts.values.map(\.installCount).reduce(0, +), installs)
        XCTAssertEqual(rig.hosts.values.map(\.removeCount).reduce(0, +), removes)
    }

    func testUnmountDetachesAndFreesSlot() async {
        let rig = VideoRig(maxAttached: 1)
        let a = rig.mount(0, url: fixture, bucket: 8)
        await rig.settleAndCommit()
        let player = rig.controller._player(for: a)
        XCTAssertTrue(rig.controller._isPlaying(a))
        rig.controller.mediaDidUnmount(a)
        XCTAssertNil(player?.currentItem, "item must be removed on unmount")
        XCTAssertEqual(player?.rate, 0)
        XCTAssertEqual(rig.hosts[a]?.removeCount, 1)
        let b = rig.mount(1, url: fixture, bucket: 3, threshold: nil)
        await rig.settleAndCommit()
        XCTAssertTrue(rig.controller._isAttached(b), "freed slot should be reusable without a swap margin")
    }

    func testBackgroundPausesAllAndForegroundResumesQualifying() async {
        let rig = VideoRig(maxAttached: 2)
        let a = rig.mount(0, url: fixture, bucket: 8)
        let b = rig.mount(1, url: fixture, bucket: 8)
        await attachAll(rig, count: 2)
        XCTAssertTrue(rig.controller._isPlaying(a) && rig.controller._isPlaying(b))
        rig.controller.mediaAppDidEnterBackground()
        XCTAssertFalse(rig.controller._isPlaying(a))
        XCTAssertFalse(rig.controller._isPlaying(b))
        XCTAssertEqual(rig.controller._player(for: a)?.rate, 0)
        rig.controller.commit()
        XCTAssertFalse(rig.controller._isPlaying(a), "commit must not resume while backgrounded")
        rig.setBucket(1, 2)
        rig.controller.mediaAppWillEnterForeground()
        rig.controller.commit()
        XCTAssertTrue(rig.controller._isPlaying(a), "qualifying video should resume")
        XCTAssertFalse(rig.controller._isPlaying(b), "non-qualifying video must stay paused")
    }

    func testMemoryWarningDetachesNonPlayingKeepsPlaying() async {
        let rig = VideoRig(maxAttached: 2)
        let playing = rig.mount(0, url: fixture, bucket: 9)
        let idle = rig.mount(1, url: fixture, bucket: 3)
        await attachAll(rig, count: 2)
        XCTAssertTrue(rig.controller._isPlaying(playing))
        XCTAssertTrue(rig.controller._isAttached(idle))
        rig.controller.mediaDidReceiveMemoryWarning()
        XCTAssertTrue(rig.controller._isAttached(playing))
        XCTAssertTrue(rig.controller._isPlaying(playing))
        XCTAssertFalse(rig.controller._isAttached(idle))
        XCTAssertEqual(rig.controller._poolSize, 1, "idle player should leave the pool")
    }

    func testLoopSeeksToZeroOnEndOfItem() async {
        let rig = VideoRig(maxAttached: 1)
        let key = rig.mount(0, url: fixture, bucket: 9, loop: true)
        await rig.settleAndCommit()
        let player = rig.controller._player(for: key)!
        let item = player.currentItem!
        await player.seek(to: CMTime(seconds: 1.5, preferredTimescale: 600))
        XCTAssertGreaterThan(player.currentTime().seconds, 1.0)
        rig.center.post(name: .AVPlayerItemDidPlayToEndTime, object: item)
        let restarted = await spin { rig.controller.loopRestartCount == 1 }
        XCTAssertTrue(restarted, "loop restart never completed")
        XCTAssertLessThan(player.currentTime().seconds, 1.0, "playback was not rewound")
    }

    func testEndOfItemIgnoredWhenNotLooping() async {
        let rig = VideoRig(maxAttached: 1)
        let key = rig.mount(0, url: fixture, bucket: 9, loop: false)
        await rig.settleAndCommit()
        let item = rig.controller._player(for: key)!.currentItem!
        rig.center.post(name: .AVPlayerItemDidPlayToEndTime, object: item)
        let restarted = await spin(timeout: 0.3) { rig.controller.loopRestartCount > 0 }
        XCTAssertFalse(restarted)
    }
}
