// VideoPreparationActorTests.swift

import AVFoundation
import CoreGraphics
import XCTest
import os

@_spi(Diagnostics) @testable import VelocityUI

private actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        let pending = waiters
        waiters = []
        for w in pending { w.resume() }
    }
}

private final class LoadProbe: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (count: 0, onMain: [Bool]()))
    var count: Int { state.withLock { $0.count } }
    var onMain: [Bool] { state.withLock { $0.onMain } }
    func record() {
        state.withLock {
            $0.count += 1
            $0.onMain.append(Thread.isMainThread)
        }
    }
}

@MainActor
final class VideoPreparationActorTests: XCTestCase {
    private func fixture(_ name: String, hue: CGFloat = 0.1) async throws -> URL {
        let url = try await VideoSpikeSupport.makeFixture(name: name, frames: 6, hue: hue)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func makeActor(
        budget: Int = 8, dimensionCache: DimensionCache? = nil, probe: LoadProbe = LoadProbe(),
        gate: Gate? = nil
    ) -> VideoPreparationActor {
        VideoPreparationActor(budget: budget, dimensionCache: dimensionCache) { _ in
            probe.record()
            await gate?.wait()
        }
    }

    private func waitUntil(_ condition: () async -> Bool) async {
        while !(await condition()) { await Task.yield() }
    }

    func testBudgetNeverExceededAndNinthEvictsLRU() async throws {
        let prep = VideoPreparationActor()
        var urls: [URL] = []
        for i in 0..<9 { urls.append(try await fixture("budget\(i)", hue: CGFloat(i) / 10)) }
        for i in 0..<8 {
            let asset = await prep.prepare(url: urls[i])
            XCTAssertNotNil(asset)
            let n = await prep.cachedURLs.count
            XCTAssertLessThanOrEqual(n, 8)
        }
        let touched = await prep.asset(for: urls[0])
        XCTAssertNotNil(touched, "touch makes url 0 most recently used")
        _ = await prep.prepare(url: urls[8])
        let cached = await prep.cachedURLs
        XCTAssertEqual(cached.count, 8)
        XCTAssertFalse(cached.contains(urls[1]), "url 1 was the LRU victim")
        XCTAssertTrue(cached.contains(urls[0]))
        XCTAssertTrue(cached.contains(urls[8]))
        let evicted = await prep.asset(for: urls[1])
        XCTAssertNil(evicted)
    }

    func testConcurrentPrepareCoalescesIntoOneLoad() async throws {
        let url = try await fixture("coalesce")
        let probe = LoadProbe()
        let gate = Gate()
        let prep = makeActor(probe: probe, gate: gate)
        let tasks = (0..<5).map { _ in Task { await prep.prepare(url: url) } }
        await waitUntil { await prep.inFlight[url]?.waiters == 5 }
        await gate.open()
        var results: [AVURLAsset] = []
        for t in tasks {
            if let a = await t.value { results.append(a) }
        }
        XCTAssertEqual(results.count, 5)
        XCTAssertTrue(results.allSatisfy { $0 === results[0] }, "all callers get the same asset")
        XCTAssertEqual(probe.count, 1, "five calls, one load")
        let inFlight = await prep.inFlightCount
        XCTAssertEqual(inFlight, 0)
    }

    func testCancelledCallerLeavesNoEntryAndNoInFlight() async throws {
        let url = try await fixture("cancelCaller")
        let other = try await fixture("cancelOther", hue: 0.5)
        let gate = Gate()
        let prep = makeActor(gate: gate)
        let task = Task { await prep.prepare(url: url) }
        await waitUntil { await prep.inFlight[url]?.waiters == 1 }
        task.cancel()
        await waitUntil { await prep.inFlightCount == 0 }
        await gate.open()
        let result = await task.value
        XCTAssertNil(result)
        _ = await prep.prepare(url: other)
        let cached = await prep.cachedURLs
        XCTAssertEqual(cached, [other], "the cancelled load never published")
        let inFlight = await prep.inFlightCount
        XCTAssertEqual(inFlight, 0)
    }

    func testCancelOneOfTwoWaitersKeepsSharedLoadAlive() async throws {
        let url = try await fixture("cancelOne")
        let gate = Gate()
        let prep = makeActor(gate: gate)
        let a = Task { await prep.prepare(url: url) }
        let b = Task { await prep.prepare(url: url) }
        await waitUntil { await prep.inFlight[url]?.waiters == 2 }
        a.cancel()
        await waitUntil { await prep.inFlight[url]?.waiters == 1 }
        await gate.open()
        let bResult = await b.value
        XCTAssertNotNil(bResult, "the surviving waiter still gets its asset")
        let aResult = await a.value
        XCTAssertNil(aResult)
    }

    func testCancelByURLAbandonsInFlightLoad() async throws {
        let url = try await fixture("cancelURL")
        let gate = Gate()
        let prep = makeActor(gate: gate)
        let task = Task { await prep.prepare(url: url) }
        await waitUntil { await prep.inFlightCount == 1 }
        await prep.cancel(url: url)
        await gate.open()
        let result = await task.value
        XCTAssertNil(result)
        let inFlight = await prep.inFlightCount
        let cached = await prep.cachedURLs
        XCTAssertEqual(inFlight, 0)
        XCTAssertTrue(cached.isEmpty)
    }

    func testPrepareRunsOffMain() async throws {
        let url = try await fixture("offMain")
        let probe = LoadProbe()
        let prep = makeActor(probe: probe)
        XCTAssertTrue(Thread.isMainThread, "caller is on main")
        _ = await prep.prepare(url: url)
        XCTAssertEqual(probe.onMain, [false], "load started off the main thread")
    }

    func testEvictAllEmptiesEverything() async throws {
        let url = try await fixture("evictAll")
        let prep = VideoPreparationActor()
        _ = await prep.prepare(url: url)
        _ = await prep.poster(for: url, targetSize: CGSize(width: 40, height: 30), scale: 1)
        await prep.evictAll()
        let cached = await prep.cachedURLs
        let asset = await prep.asset(for: url)
        XCTAssertTrue(cached.isEmpty)
        XCTAssertNil(asset)
        XCTAssertNil(prep.posters.image(for: ImageCacheKey(
            url: url, targetSize: CGSize(width: 40, height: 30), contentMode: .fill,
            cornerRadius: 0, scale: 1)))
    }

    func testEvictURLRemovesOnlyThatAsset() async throws {
        let a = try await fixture("evictA")
        let b = try await fixture("evictB", hue: 0.5)
        let prep = VideoPreparationActor()
        _ = await prep.prepare(url: a)
        _ = await prep.prepare(url: b)
        await prep.evict(url: a)
        let cached = await prep.cachedURLs
        XCTAssertEqual(cached, [b])
    }

    func testUnplayableFileReturnsNilAndIsNotCached() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("junk-\(UUID()).mp4")
        try Data(repeating: 7, count: 64).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let prep = VideoPreparationActor()
        let asset = await prep.prepare(url: url)
        XCTAssertNil(asset)
        let cached = await prep.cachedURLs
        let inFlight = await prep.inFlightCount
        XCTAssertTrue(cached.isEmpty)
        XCTAssertEqual(inFlight, 0)
    }

    func testNaturalSizeFeedsDimensionCacheWithoutOverwriting() async throws {
        let url = try await fixture("natural")
        let dc = DimensionCache()
        let prep = VideoPreparationActor(dimensionCache: dc)
        _ = await prep.prepare(url: url)
        XCTAssertEqual(dc.get(url), CGSize(width: 160, height: 90))

        let known = try await fixture("naturalKnown", hue: 0.4)
        dc.store(CGSize(width: 10, height: 10), for: known)
        _ = await prep.prepare(url: known)
        XCTAssertEqual(dc.get(known), CGSize(width: 10, height: 10), "existing entry wins")
    }

    func testPosterIsBGRAPremultipliedAtRequestedSize() async throws {
        let url = try await fixture("poster")
        let prep = VideoPreparationActor()
        let poster = await prep.poster(
            for: url, targetSize: CGSize(width: 60, height: 40), scale: 2, cornerRadius: 8)
        let image = try XCTUnwrap(poster)
        XCTAssertEqual(image.width, 120)
        XCTAssertEqual(image.height, 80)
        XCTAssertTrue(isBGRA8888(image))
        let again = await prep.poster(
            for: url, targetSize: CGSize(width: 60, height: 40), scale: 2, cornerRadius: 8)
        XCTAssertTrue(again === image, "second request is a cache hit")
    }
}
