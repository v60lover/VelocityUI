// HitchTimeAndCPUTests.swift

import XCTest
@testable import BenchmarkHost

final class HitchTimeAndCPUTests: XCTestCase {

    private let interval: CFTimeInterval = 1.0 / 60.0

    /// 61 timestamps = 60 intervals = 1 s at 60 Hz. Each listed frame arrives `lateBy` late
    /// and pushes every later frame back by the same amount, like a real stall.
    private func series(lateFrames: Set<Int>, lateBy: CFTimeInterval) -> [(ts: CFTimeInterval, target: CFTimeInterval)] {
        var out: [(ts: CFTimeInterval, target: CFTimeInterval)] = []
        var ts: CFTimeInterval = 0
        var target: CFTimeInterval = 0
        for i in 0...60 {
            if i > 0 {
                ts += interval + (lateFrames.contains(i) ? lateBy : 0)
                target += interval
            }
            out.append((ts: ts, target: target))
        }
        return out
    }

    func testOneLongStallAndTenShortStallsHaveEqualHitchTimeButDifferentCounts() {
        let one = benchmarkComputeFrameStats(timestamps: series(lateFrames: [30], lateBy: 0.050), hitchSlack: 0.004)
        let ten = benchmarkComputeFrameStats(timestamps: series(lateFrames: Set(stride(from: 5, through: 50, by: 5)), lateBy: 0.005), hitchSlack: 0.004)

        XCTAssertEqual(one.hitchCount, 1)
        XCTAssertEqual(ten.hitchCount, 10)
        XCTAssertEqual(one.hitchTimeMs, 50, accuracy: 0.01)
        XCTAssertEqual(ten.hitchTimeMs, 50, accuracy: 0.01)

        // Span = 1 s of frames + the 50 ms of lateness.
        XCTAssertEqual(one.hitchTimeRatioMsPerSec, 50 / 1.05, accuracy: 0.01)
        XCTAssertEqual(ten.hitchTimeRatioMsPerSec, 50 / 1.05, accuracy: 0.01)
    }

    func testLatenessUnderSlackAddsNoHitchTime() {
        let stats = benchmarkComputeFrameStats(timestamps: series(lateFrames: [10, 20], lateBy: 0.003), hitchSlack: 0.004)
        XCTAssertEqual(stats.hitchCount, 0)
        XCTAssertEqual(stats.hitchTimeMs, 0)
        XCTAssertEqual(stats.hitchTimeRatioMsPerSec, 0)
    }

    func testPerfectFramesHaveZeroHitchTime() {
        let stats = benchmarkComputeFrameStats(timestamps: series(lateFrames: [], lateBy: 0), hitchSlack: 0.004)
        XCTAssertEqual(stats.hitchTimeMs, 0)
        XCTAssertEqual(stats.hitchTimeRatioMsPerSec, 0)
    }

    func testProcessCPUTimeGrowsAcrossBusyLoop() {
        let before = benchmarkProcessCPUTimeSeconds()
        XCTAssertGreaterThan(before, 0)

        var acc: UInt64 = 0
        let deadline = Date().addingTimeInterval(0.2)
        while Date() < deadline { acc &+= UInt64.random(in: 0...1) }
        XCTAssertNotEqual(acc, .max)

        let after = benchmarkProcessCPUTimeSeconds()
        XCTAssertGreaterThan(after - before, 0.1, "a 0.2 s busy loop must show up as CPU time")
    }
}
