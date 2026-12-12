// GIFActorConcurrencyTests.swift

#if canImport(UIKit)
import CoreGraphics
import Foundation
import os
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

/// Serves one GIF for every request on the injected session and counts requests.
private final class GIFServingURLProtocol: URLProtocol {
    private static let state = OSAllocatedUnfairLock(initialState: (count: 0, data: Data()))

    static var count: Int { state.withLock { $0.count } }
    static func reset(serving data: Data) { state.withLock { $0 = (0, data) } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let data = Self.state.withLock { s -> Data in s.count += 1; return s.data }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Holds every decode that enters it until `open()`. Counts entries so tests poll on state, not time.
private actor DecodeGate {
    private(set) var entered = 0
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func enter() async {
        entered += 1
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}

final class GIFActorConcurrencyTests: XCTestCase {
    private var files: [URL] = []

    override func tearDown() {
        for url in files { try? FileManager.default.removeItem(at: url) }
        files.removeAll()
        super.tearDown()
    }

    private func gifData(frames: Int) -> Data {
        SpikeGIF.build(width: 32, height: 32, frames: (0..<frames).map { SpikeGIF.patternFrame(size: 32, index: $0) })
    }

    private func fileGIF(frames: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        try gifData(frames: frames).write(to: url)
        files.append(url)
        return url
    }

    private func key(_ id: String) -> BlockKey { BlockKey(itemID: id, index: 0) }

    private func prepare(_ actor: GIFActor, _ k: BlockKey, _ url: URL) async throws {
        _ = try unwrap(await actor.prepare(k, url: url, targetSize: CGSize(width: 32, height: 32), cornerRadius: 0, scale: 1))
    }

    /// Yields until `condition` holds; fails instead of hanging.
    private func waitUntil(_ what: String, _ condition: () async -> Bool) async {
        let deadline = Date().addingTimeInterval(10)
        while await !condition() {
            if Date() > deadline { XCTFail("timed out waiting for \(what)"); return }
            await Task.yield()
        }
    }

    // MARK: - Fetch

    func testConcurrentPreparesShareOneFetchOnInjectedSession() async throws {
        GIFServingURLProtocol.reset(serving: gifData(frames: 3))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GIFServingURLProtocol.self]
        let actor = GIFActor(session: URLSession(configuration: config))
        let url = URL(string: "https://example.invalid/cat.gif")!

        let infos = await withTaskGroup(of: GIFInfo?.self) { group in
            for i in 0..<8 {
                group.addTask {
                    await actor.prepare(BlockKey(itemID: "c\(i)", index: 0), url: url,
                                        targetSize: CGSize(width: 32, height: 32), cornerRadius: 0, scale: 1)
                }
            }
            return await group.reduce(into: [GIFInfo?]()) { $0.append($1) }
        }
        XCTAssertEqual(infos.compactMap { $0?.frameCount }, Array(repeating: 3, count: 8))
        XCTAssertEqual(GIFServingURLProtocol.count, 1, "one network request for 8 players")
        let fetches = await actor._testFetchCount()
        XCTAssertEqual(fetches, 1)

        // Each player decodes from its own source and ring.
        let a = await actor.frame(at: 0, for: BlockKey(itemID: "c0", index: 0))
        let b = await actor.frame(at: 2, for: BlockKey(itemID: "c1", index: 0))
        XCTAssertNotNil(a)
        XCTAssertNotNil(b)
        let ringA = await actor._testResidentIndices(for: BlockKey(itemID: "c0", index: 0))
        XCTAssertEqual(ringA, [0])

        for i in 0..<8 { await actor.release(BlockKey(itemID: "c\(i)", index: 0)) }
        let hasBytes = await actor._testHasBytes(for: url)
        XCTAssertFalse(hasBytes)
    }

    // MARK: - Decode cap and cancellation

    func testConcurrentDecodesNeverExceedCap() async throws {
        let actor = GIFActor()
        let url = try fileGIF(frames: 4)
        let keys = (0..<4).map { key("cap\($0)") }
        for k in keys { try await prepare(actor, k, url) }
        let gate = DecodeGate()
        await actor._testSetDecodeBodyGate { await gate.enter() }

        let tasks = keys.map { k in Task { await actor.frame(at: 0, for: k) } }
        await waitUntil("2 decodes holding slots and 2 queued") {
            let waiting = await actor._testDecodeWaiterCount(priority: .visible)
            return await gate.entered == 2 && waiting == 2
        }
        let entered = await gate.entered
        XCTAssertEqual(entered, 2, "only 2 decodes run at once")

        await gate.open()
        for task in tasks {
            let image = await task.value
            XCTAssertNotNil(image)
        }
        let finalEntered = await gate.entered
        XCTAssertEqual(finalEntered, 4)
    }

    func testReleaseCancelsDecodesAndReturnsEverySlot() async throws {
        let actor = GIFActor()
        let url = try fileGIF(frames: 4)
        let a = key("a"), b = key("b")
        try await prepare(actor, a, url)
        try await prepare(actor, b, url)
        let gate = DecodeGate()
        await actor._testSetDecodeBodyGate { await gate.enter() }

        // a0 and a1 hold both slots inside the gate; a2 and b0 queue on the semaphore.
        let a0 = Task { await actor.frame(at: 0, for: a) }
        await waitUntil("a0 holds a slot") { await gate.entered == 1 }
        let a1 = Task { await actor.prefetch(after: 0, count: 1, for: a) }
        await waitUntil("a1 holds a slot") { await gate.entered == 2 }
        let a2 = Task { await actor.frame(at: 2, for: a) }
        await waitUntil("a2 queued") { await actor._testDecodeWaiterCount(priority: .visible) == 1 }
        let b0 = Task { await actor.frame(at: 0, for: b) }
        await waitUntil("b0 queued") { await actor._testDecodeWaiterCount(priority: .visible) == 2 }

        await actor.release(a)
        await waitUntil("a2 left the queue without a slot") {
            await actor._testDecodeWaiterCount(priority: .visible) == 1
        }
        await gate.open()

        let resultA0 = await a0.value
        XCTAssertNil(resultA0, "released player's frame is dropped")
        await a1.value
        let resultA2 = await a2.value
        XCTAssertNil(resultA2)
        let resultB0 = await b0.value
        XCTAssertNotNil(resultB0, "b0 gets a slot freed by the cancelled decodes")
        let ringA = await actor._testResidentIndices(for: a)
        XCTAssertEqual(ringA, [])

        // Both slots are free again: two new decodes enter the gate at the same time.
        let gate2 = DecodeGate()
        await actor._testSetDecodeBodyGate { await gate2.enter() }
        let c = key("c"), d = key("d")
        try await prepare(actor, c, url)
        try await prepare(actor, d, url)
        let c0 = Task { await actor.frame(at: 0, for: c) }
        let d0 = Task { await actor.frame(at: 0, for: d) }
        await waitUntil("both slots acquired") { await gate2.entered == 2 }
        await gate2.open()
        let resultC = await c0.value
        let resultD = await d0.value
        XCTAssertNotNil(resultC)
        XCTAssertNotNil(resultD)
    }

    func testVisibleRequestJoinsAndElevatesQueuedPrefetch() async throws {
        let actor = GIFActor(maxConcurrentDecodes: 1)
        let url = try fileGIF(frames: 4)
        let a = key("e"), b = key("f")
        try await prepare(actor, a, url)
        try await prepare(actor, b, url)
        let gate = DecodeGate()
        await actor._testSetDecodeBodyGate { await gate.enter() }

        let holder = Task { await actor.frame(at: 0, for: b) }
        await waitUntil("holder has the slot") { await gate.entered == 1 }
        let prefetch = Task { await actor.prefetch(after: 0, count: 1, for: a) }
        await waitUntil("prefetch queued at ahead") { await actor._testDecodeWaiterCount(priority: .ahead) == 1 }
        let visible = Task { await actor.frame(at: 1, for: a) }
        await waitUntil("prefetch elevated to visible") {
            let ahead = await actor._testDecodeWaiterCount(priority: .ahead)
            let vis = await actor._testDecodeWaiterCount(priority: .visible)
            return ahead == 0 && vis == 1
        }
        await gate.open()
        _ = await holder.value
        await prefetch.value
        let image = await visible.value
        XCTAssertNotNil(image)
        let entered = await gate.entered
        XCTAssertEqual(entered, 2, "the visible request joined the prefetch decode, no second decode")
    }
}
#endif
