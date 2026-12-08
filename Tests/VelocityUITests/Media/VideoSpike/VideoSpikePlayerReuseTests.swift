// VideoSpikePlayerReuseTests.swift

import AVFoundation
import XCTest

/// Spike VelocityUI-ns55.1 Q1 and Q2: replaceCurrentItem reuse, off-main asset load, main-thread cost.
@MainActor
final class VideoSpikePlayerReuseTests: XCTestCase {
    private let iterations = 130
    private let warmup = 10

    func testReplaceCurrentItemKeepsSamePlayerAndBecomesReady() async throws {
        let url = try await VideoSpikeSupport.makeFixture(name: "reuse")
        let asset = AVURLAsset(url: url)
        let player = AVPlayer()
        let layer = AVPlayerLayer(player: player)
        let first = AVPlayerItem(asset: asset)
        let second = AVPlayerItem(asset: AVURLAsset(url: url))

        player.replaceCurrentItem(with: first)
        try await waitForStatus(first)
        let id = ObjectIdentifier(player)
        player.replaceCurrentItem(with: second)
        try await waitForStatus(second)

        XCTAssertEqual(ObjectIdentifier(player), id)
        XCTAssertTrue(player.currentItem === second)
        XCTAssertTrue(layer.player === player, "layer keeps its player across replaceCurrentItem")
        player.replaceCurrentItem(with: nil)
        XCTAssertNil(player.currentItem)
    }

    func testReplaceVersusFreshPlayerCost() async throws {
        let url = try await VideoSpikeSupport.makeFixture(name: "cost")
        let asset = AVURLAsset(url: url)
        let n = iterations
        let reuseItems = (0..<n).map { _ in AVPlayerItem(asset: asset) }
        let freshItems = (0..<n).map { _ in AVPlayerItem(asset: asset) }

        let warm = AVPlayer()
        var replaceMs: [Double] = []
        for item in reuseItems { replaceMs.append(VideoSpikeSupport.timeMs { warm.replaceCurrentItem(with: item) }) }

        var freshMs: [Double] = []
        var keep: [AVPlayer] = []
        for item in freshItems {
            freshMs.append(VideoSpikeSupport.timeMs { keep.append(AVPlayer(playerItem: item)) })
        }
        let r = VideoSpikeSupport.stats(replaceMs, dropFirst: warmup)
        let f = VideoSpikeSupport.stats(freshMs, dropFirst: warmup)
        print("[VideoSpike] replaceCurrentItem on warm player: \(r)")
        print("[VideoSpike] fresh AVPlayer(playerItem:):       \(f)")
        XCTAssertEqual(keep.count, n)
    }

    func testMainThreadCostOfItemCreationAndReplace() async throws {
        let url = try await VideoSpikeSupport.makeFixture(name: "main")
        let asset = AVURLAsset(url: url)
        _ = try await asset.load(.isPlayable, .tracks)
        let player = AVPlayer()
        var createMs: [Double] = []
        var replaceMs: [Double] = []
        var totalMs: [Double] = []
        for _ in 0..<iterations {
            var item: AVPlayerItem?
            let c = VideoSpikeSupport.timeMs { item = AVPlayerItem(asset: asset) }
            let r = VideoSpikeSupport.timeMs { player.replaceCurrentItem(with: item) }
            createMs.append(c)
            replaceMs.append(r)
            totalMs.append(c + r)
        }
        let t = VideoSpikeSupport.stats(totalMs, dropFirst: warmup)
        print("[VideoSpike] AVPlayerItem(asset: prepared) create:  \(VideoSpikeSupport.stats(createMs, dropFirst: warmup))")
        print("[VideoSpike] replaceCurrentItem (prepared item):    \(VideoSpikeSupport.stats(replaceMs, dropFirst: warmup))")
        print("[VideoSpike] create + replace total:                \(t)")
        XCTAssertLessThan(t.median, 50, "sanity bound only; the 2 ms decision is read from the log")
    }

    func testIsReadyForDisplayOnPreparedAsset() async throws {
        let url = try await VideoSpikeSupport.makeFixture(name: "display")
        let asset = AVURLAsset(url: url)
        _ = try await asset.load(.isPlayable, .tracks)
        let player = AVPlayer()
        let layer = AVPlayerLayer(player: player)
        layer.frame = CGRect(x: 0, y: 0, width: 160, height: 90)
        let ready = expectation(description: "isReadyForDisplay")
        let start = DispatchTime.now().uptimeNanoseconds
        nonisolated(unsafe) var elapsedMs = 0.0
        let obs = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { l, _ in
            if l.isReadyForDisplay {
                elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                ready.fulfill()
            }
        }
        player.isMuted = true
        player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
        player.play()
        await fulfillment(of: [ready], timeout: 10)
        obs.invalidate()
        print(String(format: "[VideoSpike] simulator isReadyForDisplay (prepared, local fixture): %.1f ms", elapsedMs))
        player.pause()
    }

    private func waitForStatus(_ item: AVPlayerItem) async throws {
        let ready = expectation(description: "item ready")
        let obs = item.observe(\.status, options: [.initial, .new]) { i, _ in
            if i.status != .unknown { ready.fulfill() }
        }
        await fulfillment(of: [ready], timeout: 10)
        obs.invalidate()
        XCTAssertEqual(item.status, .readyToPlay, "\(String(describing: item.error))")
    }
}
