// GIFActorTests.swift

#if canImport(UIKit)
import CoreGraphics
import Foundation
import os
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

/// `XCTUnwrap` takes an autoclosure, which cannot hold `await`.
func unwrap<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) throws -> T {
    try XCTUnwrap(value, file: file, line: line)
}

/// Decode output, delay rule, ring budget, feed ceiling and memory-warning behaviour of `GIFActor`.
final class GIFActorTests: XCTestCase {
    private var files: [URL] = []

    override func tearDown() {
        for url in files { try? FileManager.default.removeItem(at: url) }
        files.removeAll()
        super.tearDown()
    }

    private func write(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        try data.write(to: url)
        files.append(url)
        return url
    }

    private func patternGIF(frames: Int, size: Int = 40) throws -> URL {
        try write(SpikeGIF.build(
            width: size, height: size,
            frames: (0..<frames).map { SpikeGIF.patternFrame(size: size, index: $0) }))
    }

    private func key(_ id: String) -> BlockKey { BlockKey(itemID: id, index: 0) }

    /// 40x40 px frames at scale 1: 6_400 bytes each.
    private let frameBytes = 40 * 40 * 4

    // MARK: - Budget

    func testBudgetTiersFromPhysicalMemory() {
        let gib: UInt64 = 1 << 30, mib = 1 << 20
        XCTAssertEqual(GIFMemoryBudget.forPhysicalMemory(2 * gib).perGIFBytes, 4 * mib)
        XCTAssertEqual(GIFMemoryBudget.forPhysicalMemory(3 * gib).perGIFBytes, 4 * mib)
        XCTAssertEqual(GIFMemoryBudget.forPhysicalMemory(4 * gib).perGIFBytes, 8 * mib)
        XCTAssertEqual(GIFMemoryBudget.forPhysicalMemory(6 * gib).perGIFBytes, 8 * mib)
        XCTAssertEqual(GIFMemoryBudget.forPhysicalMemory(8 * gib).perGIFBytes, 16 * mib)
        XCTAssertEqual(GIFMemoryBudget.forPhysicalMemory(8 * gib).feedCeilingBytes, 128 * mib)
    }

    func testRingCapacityRule() {
        let budget = GIFMemoryBudget(perGIFBytes: 100, feedCeilingBytes: 1_000)
        XCTAssertEqual(budget.ringCapacity(frameBytes: 10, frameCount: 10), 10, "whole GIF fits: keep all")
        XCTAssertEqual(budget.ringCapacity(frameBytes: 30, frameCount: 10), 3, "budget / frameBytes")
        XCTAssertEqual(budget.ringCapacity(frameBytes: 80, frameCount: 10), 2, "floor of 2 frames")
        XCTAssertEqual(budget.ringCapacity(frameBytes: 500, frameCount: 1), 1, "never above frameCount")
    }

    func testRingNeverExceedsBudgetForAnyFrameCount() async throws {
        let budget = GIFMemoryBudget(perGIFBytes: 4 * frameBytes, feedCeilingBytes: 100 * frameBytes)
        for count in [3, 4, 12, 60] {
            let actor = GIFActor(budget: budget)
            let k = key("g\(count)")
            let info = try unwrap(await actor.prepare(
                k, url: try patternGIF(frames: count), targetSize: CGSize(width: 40, height: 40),
                cornerRadius: 0, scale: 1))
            XCTAssertEqual(info.ringCapacity, min(count, 4))
            for tick in 0..<(2 * count) {
                let image = await actor.frame(at: tick, for: k)
                XCTAssertNotNil(image, "frame \(tick) of \(count)")
                await actor.prefetch(after: tick, count: 10, for: k)
                let resident = await actor._testResidentIndices(for: k)
                XCTAssertLessThanOrEqual(resident.count, info.ringCapacity, "count \(count) tick \(tick)")
                XCTAssertTrue(resident.contains(tick % count), "current frame stays resident")
                let bytes = await actor._testResidentBytes()
                XCTAssertLessThanOrEqual(bytes, budget.perGIFBytes, "count \(count) tick \(tick)")
            }
            if count <= 4 {
                let resident = await actor._testResidentIndices(for: k)
                XCTAssertEqual(resident, Array(0..<count), "a GIF that fits keeps every frame")
            }
        }
    }

    func testFeedCeilingShrinksLeastVisiblePlayerFirst() async throws {
        let budget = GIFMemoryBudget(perGIFBytes: 4 * frameBytes, feedCeilingBytes: 6 * frameBytes)
        let actor = GIFActor(budget: budget)
        let url = try patternGIF(frames: 8)
        let low = key("low"), high = key("high")
        for k in [low, high] {
            _ = try unwrap(await actor.prepare(k, url: url, targetSize: CGSize(width: 40, height: 40), cornerRadius: 0, scale: 1))
        }
        await actor.setVisibility(2, for: low)
        await actor.setVisibility(9, for: high)

        _ = await actor.frame(at: 0, for: low)
        await actor.prefetch(after: 0, count: 3, for: low)
        let lowFull = await actor._testResidentIndices(for: low)
        XCTAssertEqual(lowFull.count, 4)

        for i in 0..<4 {
            _ = await actor.frame(at: i, for: high)
            let bytes = await actor._testResidentBytes()
            XCTAssertLessThanOrEqual(bytes, budget.feedCeilingBytes, "after high frame \(i)")
        }
        let lowAfter = await actor._testResidentIndices(for: low)
        XCTAssertEqual(lowAfter, [0], "least visible player drops to its current frame")
        let highAfter = await actor._testResidentIndices(for: high)
        XCTAssertEqual(highAfter.count, 4)

        // Prefetch stops at the ceiling instead of decoding frames it would evict.
        await actor.prefetch(after: 3, count: 4, for: low)
        let bytes = await actor._testResidentBytes()
        XCTAssertLessThanOrEqual(bytes, budget.feedCeilingBytes)
    }

    func testPausedPlayerKeepsOnlyCurrentFrame() async throws {
        let actor = GIFActor(budget: GIFMemoryBudget(perGIFBytes: 4 * frameBytes, feedCeilingBytes: 40 * frameBytes))
        let k = key("p")
        _ = try unwrap(await actor.prepare(k, url: try patternGIF(frames: 8), targetSize: CGSize(width: 40, height: 40), cornerRadius: 0, scale: 1))
        _ = await actor.frame(at: 5, for: k)
        await actor.prefetch(after: 5, count: 3, for: k)
        await actor.setVisibility(0, for: k)
        let resident = await actor._testResidentIndices(for: k)
        XCTAssertEqual(resident, [5])
    }

    // MARK: - Memory warning

    func testEvictAllFloorCoolDownAndThreeWarningLock() async throws {
        let clock = OSAllocatedUnfairLock(initialState: 100.0)
        let actor = GIFActor(
            budget: GIFMemoryBudget(perGIFBytes: 4 * frameBytes, feedCeilingBytes: 40 * frameBytes),
            now: { clock.withLock { $0 } })
        let k = key("m")
        _ = try unwrap(await actor.prepare(k, url: try patternGIF(frames: 8), targetSize: CGSize(width: 40, height: 40), cornerRadius: 0, scale: 1))
        _ = await actor.frame(at: 2, for: k)
        await actor.prefetch(after: 2, count: 3, for: k)
        var resident = await actor._testResidentIndices(for: k)
        XCTAssertEqual(resident, [2, 3, 4, 5])

        await actor.evictAll()
        resident = await actor._testResidentIndices(for: k)
        XCTAssertEqual(resident, [2], "ring drops to the current frame")

        clock.withLock { $0 += 4.9 }
        await actor.prefetch(after: 2, count: 3, for: k)
        _ = await actor.frame(at: 3, for: k)
        resident = await actor._testResidentIndices(for: k)
        XCTAssertEqual(resident, [3], "during the cool-down the ring stays at 1 frame")

        clock.withLock { $0 += 0.2 }
        await actor.prefetch(after: 3, count: 3, for: k)
        resident = await actor._testResidentIndices(for: k)
        XCTAssertEqual(resident.count, 4, "after the cool-down the ring refills")

        await actor.evictAll()
        clock.withLock { $0 += 10 }
        await actor.evictAll()
        clock.withLock { $0 += 1_000 }
        await actor.prefetch(after: 3, count: 3, for: k)
        _ = await actor.frame(at: 4, for: k)
        resident = await actor._testResidentIndices(for: k)
        XCTAssertEqual(resident, [4], "after the third warning rings stay at 1 frame")
    }

    // MARK: - Frame format

    func testFramesAreBGRAAtPixelSizeWithTransparentRoundedCorners() async throws {
        let red = SpikeGIFFrame(width: 40, height: 40, indices: [UInt8](repeating: 1, count: 1_600))
        let url = try write(SpikeGIF.build(width: 40, height: 40, frames: [red, red]))
        let actor = GIFActor()
        let k = key("r")
        _ = try unwrap(await actor.prepare(k, url: url, targetSize: CGSize(width: 15, height: 15), cornerRadius: 5, scale: 2))
        let image = try unwrap(await actor.frame(at: 1, for: k))
        XCTAssertTrue(isBGRA8888(image))
        XCTAssertEqual(image.width, 30)
        XCTAssertEqual(image.height, 30)
        let px = try XCTUnwrap(SpikePixels(image))
        XCTAssertEqual(px.at(0, 0).a, 0, "rounded corner is transparent")
        XCTAssertEqual(px.at(29, 29).a, 0, "rounded corner is transparent")
        let center = px.at(15, 15)
        XCTAssertEqual(center.a, 255)
        XCTAssertGreaterThan(center.r, 200)
        XCTAssertLessThan(center.g, 50)
    }

    func testFitLeavesLetterboxTransparent() async throws {
        let wide = SpikeGIFFrame(width: 40, height: 20, indices: [UInt8](repeating: 2, count: 800))
        let url = try write(SpikeGIF.build(width: 40, height: 20, frames: [wide]))
        let actor = GIFActor()
        let k = key("fit")
        _ = try unwrap(await actor.prepare(k, url: url, targetSize: CGSize(width: 40, height: 40), contentMode: .fit, cornerRadius: 0, scale: 1))
        let image = try unwrap(await actor.frame(at: 0, for: k))
        XCTAssertTrue(isBGRA8888(image))
        let px = try XCTUnwrap(SpikePixels(image))
        XCTAssertEqual(px.at(20, 2).a, 0, "band above the image is transparent")
        XCTAssertEqual(px.at(20, 20).a, 255)
        XCTAssertGreaterThan(px.at(20, 20).b, 200)
    }

    // MARK: - Timing and single frame

    func testDelayRuleAndLoopCount() async throws {
        let delays: [UInt16] = [0, 1, 2, 5, 10, 50]
        let frames = delays.enumerated().map { SpikeGIF.patternFrame(size: 8, index: $0.offset, delay: $0.element) }
        let url = try write(SpikeGIF.build(width: 8, height: 8, frames: frames, loopCount: 3))
        let actor = GIFActor()
        let info = try unwrap(await actor.prepare(key("d"), url: url, targetSize: CGSize(width: 8, height: 8), cornerRadius: 0, scale: 1))
        let expected: [TimeInterval] = [0.1, 0.1, 0.02, 0.05, 0.1, 0.5]
        XCTAssertEqual(info.delays.count, expected.count)
        for (got, want) in zip(info.delays, expected) { XCTAssertEqual(got, want, accuracy: 0.0001) }
        XCTAssertEqual(info.loopCount, 4, "NETSCAPE repeat 3 = 4 plays, as ImageIO reports it")
        XCTAssertEqual(gifFrameDelay(nil), 0.1, accuracy: 0.0001)
    }

    func testSingleFrameGIFIsStatic() async throws {
        let url = try write(SpikeGIF.build(width: 20, height: 20, frames: [SpikeGIF.patternFrame(size: 20, index: 0)]))
        let actor = GIFActor()
        let k = key("s")
        let info = try unwrap(await actor.prepare(k, url: url, targetSize: CGSize(width: 20, height: 20), cornerRadius: 0, scale: 1))
        XCTAssertEqual(info.frameCount, 1)
        XCTAssertFalse(info.isAnimated)
        XCTAssertEqual(info.ringCapacity, 1)
        XCTAssertEqual(info.loopCount, 0, "NETSCAPE repeat 0 = forever")
        await actor.prefetch(after: 0, count: 5, for: k)
        let image = await actor.frame(at: 7, for: k)
        XCTAssertNotNil(image)
        let resident = await actor._testResidentIndices(for: k)
        XCTAssertEqual(resident, [0])
    }

    func testPrepareReusesSameSpecAndReplacesDifferentSpec() async throws {
        let url = try patternGIF(frames: 4)
        let actor = GIFActor()
        let k = key("x")
        let first = try unwrap(await actor.prepare(k, url: url, targetSize: CGSize(width: 40, height: 40), cornerRadius: 0, scale: 1))
        _ = await actor.frame(at: 1, for: k)
        let again = try unwrap(await actor.prepare(k, url: url, targetSize: CGSize(width: 40, height: 40), cornerRadius: 0, scale: 1))
        XCTAssertEqual(first, again)
        var resident = await actor._testResidentIndices(for: k)
        XCTAssertEqual(resident, [1], "same spec keeps the ring")
        _ = try unwrap(await actor.prepare(k, url: url, targetSize: CGSize(width: 20, height: 20), cornerRadius: 0, scale: 1))
        resident = await actor._testResidentIndices(for: k)
        XCTAssertEqual(resident, [], "different spec starts a fresh player")
        let frameBytes = await actor._testFrameBytes(for: k)
        XCTAssertEqual(frameBytes, 20 * 20 * 4)
        let fetches = await actor._testFetchCount()
        XCTAssertEqual(fetches, 1, "bytes are reused while a player holds the URL")
        await actor.release(k)
        let hasBytes = await actor._testHasBytes(for: url)
        XCTAssertFalse(hasBytes, "bytes drop with the last player")
    }
}
#endif
