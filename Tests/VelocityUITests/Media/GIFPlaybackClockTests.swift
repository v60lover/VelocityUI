// GIFPlaybackClockTests.swift

#if canImport(UIKit)
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

/// Timing math of one GIF player, with no actor, no display link and no sleeping.
final class GIFPlaybackClockTests: XCTestCase {
    func testDelaysAreHonouredFrameByFrame() {
        var clock = GIFPlaybackClock(delays: [0.1, 0.2, 0.3], loopLimit: 0)
        clock = clock.proposal(after: 0.09)
        XCTAssertEqual(clock.index, 0, "0.09 s is still inside frame 0's 0.1 s")
        clock = clock.proposal(after: 0.02)
        XCTAssertEqual(clock.index, 1, "0.11 s total moves to frame 1")
        clock = clock.proposal(after: 0.18)
        XCTAssertEqual(clock.index, 1, "frame 1 lasts 0.2 s; 0.19 s spent")
        clock = clock.proposal(after: 0.02)
        XCTAssertEqual(clock.index, 2)
    }

    func testLateTickSkipsFramesInsteadOfDrifting() {
        let clock = GIFPlaybackClock(delays: Array(repeating: 0.1, count: 10), loopLimit: 0)
        let late = clock.proposal(after: 0.35)
        XCTAssertEqual(late.index, 3, "0.35 s at 0.1 s per frame lands on frame 3, skipping 1 and 2")
        XCTAssertEqual(late.accumulator, 0.05, accuracy: 1e-9, "leftover time is carried, not dropped")
    }

    func testOneTickNeverAccountsForMoreThanOneSecond() {
        let clock = GIFPlaybackClock(delays: Array(repeating: 0.25, count: 4), loopLimit: 0)
        let stalled = clock.proposal(after: 30)
        XCTAssertEqual(stalled.playsDone, 1, "1 s cap = one play of four 0.25 s frames, not 30")
        XCTAssertEqual(stalled.index, 0)
    }

    func testLoopLimitStopsOnTheLastFrame() {
        let clock = GIFPlaybackClock(delays: [0.1, 0.1, 0.1], loopLimit: 2)
        let first = clock.proposal(after: 0.35)
        XCTAssertEqual(first.playsDone, 1)
        XCTAssertFalse(first.isFinished)
        let done = first.proposal(after: 0.5)
        XCTAssertTrue(done.isFinished, "second play ends the GIF")
        XCTAssertEqual(done.index, 2, "a finished GIF rests on its last frame")
        XCTAssertEqual(done.proposal(after: 1), done, "a finished clock does not move")
    }

    func testLoopLimitZeroLoopsForever() {
        var clock = GIFPlaybackClock(delays: [0.1, 0.1], loopLimit: 0)
        for _ in 0..<50 { clock = clock.proposal(after: 0.5) }
        XCTAssertFalse(clock.isFinished)
        XCTAssertGreaterThan(clock.playsDone, 100)
    }

    func testHoldDropsCarriedTimeAndResetGoesToFrameZero() {
        var clock = GIFPlaybackClock(delays: [0.1, 0.1, 0.1], loopLimit: 1).proposal(after: 0.15)
        clock.hold()
        XCTAssertEqual(clock.accumulator, 0)
        XCTAssertEqual(clock.index, 1)
        clock.reset()
        XCTAssertEqual(clock.index, 0)
        XCTAssertEqual(clock.playsDone, 0)
    }

    func testSingleFrameNeverMoves() {
        let clock = GIFPlaybackClock(delays: [0.1], loopLimit: 0)
        XCTAssertEqual(clock.proposal(after: 5).index, 0)
    }

    func testFrameRateFollowsTheFastestGIF() {
        XCTAssertEqual(GIFPlaybackDriver.frameRateRange(shortestDelay: 0.1).preferred, 20, "10 fps GIF ticks at 20")
        XCTAssertEqual(GIFPlaybackDriver.frameRateRange(shortestDelay: 0.02).preferred, 100)
        XCTAssertEqual(GIFPlaybackDriver.frameRateRange(shortestDelay: 0.001).preferred, 120, "capped at 120")
    }
}
#endif
