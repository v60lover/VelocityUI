// LivePosterCacheTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

/// Records where and how often posters were drawn.
final class PosterProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var _draws = 0
    private var _drewOnMain = false
    var draws: Int { lock.withLock { _draws } }
    var drewOnMain: Bool { lock.withLock { _drewOnMain } }
    func record() { lock.withLock { _draws += 1; if Thread.isMainThread { _drewOnMain = true } } }
}

/// Draws an opaque RGBA (not BGRA) square, so normalisation is observable.
struct ProbeContent: LiveLayerContent {
    let probe: PosterProbe
    var drawsNothing = false
    var duration: TimeInterval { 1 }
    static func == (a: ProbeContent, b: ProbeContent) -> Bool { a.probe === b.probe && a.drawsNothing == b.drawsNothing }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(probe)); hasher.combine(drawsNothing) }
    @MainActor func makeLayer(size: CGSize) -> CALayer { CALayer() }
    func poster(progress: Double, size: CGSize, scale: CGFloat) -> CGImage? {
        probe.record()
        if drawsNothing { return nil }
        let w = Int(size.width * scale), h = Int(size.height * scale)
        let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx?.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx?.makeImage()
    }
}

@MainActor
final class LivePosterCacheTests: XCTestCase {
    private let probe = PosterProbe()

    private func descriptor(_ playback: LivePlayback = .once, drawsNothing: Bool = false) -> LiveLayerDescriptor {
        LiveLayerNode(ProbeContent(probe: probe, drawsNothing: drawsNothing),
                      size: CGSize(width: 10, height: 10), playback: playback).descriptor
    }

    private func load(_ cache: LivePosterCache, _ d: LiveLayerDescriptor) async -> CGImage? {
        let key = LivePosterCache.key(for: d, scale: 2)
        let done = expectation(description: "poster delivered")
        var result: CGImage?
        cache.request(key, descriptor: d, scale: 2) { image in
            result = image
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 5)
        return result
    }

    func testOnceRestsOnTheFinalFrameAndLoopOnTheFirst() {
        XCTAssertEqual(LivePosterCache.key(for: descriptor(.once), scale: 2).progress, 1)
        XCTAssertEqual(LivePosterCache.key(for: descriptor(.loop), scale: 2).progress, 0)
        XCTAssertEqual(LivePosterCache.key(for: descriptor(), scale: 3).pixelWidth, 30)
    }

    func testPosterIsDrawnOffMainAndNormalisedToBGRA() async throws {
        let loaded = await load(LivePosterCache(), descriptor())
        let image = try XCTUnwrap(loaded)
        XCTAssertFalse(probe.drewOnMain, "posters must never be drawn on the main thread")
        XCTAssertTrue(isBGRA8888(image))
        XCTAssertEqual(image.width, 20)
    }

    func testCachedPosterIsNotDrawnAgain() async {
        let cache = LivePosterCache()
        _ = await load(cache, descriptor())
        XCTAssertNotNil(cache.cached(LivePosterCache.key(for: descriptor(), scale: 2)))
        _ = await load(cache, descriptor())
        XCTAssertEqual(probe.draws, 1)
    }

    func testOverlappingRequestsShareOneDraw() async {
        let cache = LivePosterCache()
        let d = descriptor()
        let key = LivePosterCache.key(for: d, scale: 2)
        let both = expectation(description: "both delivered")
        both.expectedFulfillmentCount = 2
        cache.request(key, descriptor: d, scale: 2) { _ in both.fulfill() }
        cache.request(key, descriptor: d, scale: 2) { _ in both.fulfill() }
        await fulfillment(of: [both], timeout: 5)
        XCTAssertEqual(probe.draws, 1)
        XCTAssertEqual(cache.drawCount, 1)
    }

    func testContentWithoutPosterDeliversNil() async {
        let image = await load(LivePosterCache(), descriptor(drawsNothing: true))
        XCTAssertNil(image)
    }
}
#endif
