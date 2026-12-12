// VideoCellHostTests.swift

#if canImport(UIKit)
import AVFoundation
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

/// Player layer that records the poster opacity at the moment it is removed.
private final class ProbeLayer: AVPlayerLayer {
    var posterOpacityAtRemoval: Float?
    weak var poster: CALayer?
    override func removeFromSuperlayer() {
        posterOpacityAtRemoval = poster?.opacity
        super.removeFromSuperlayer()
    }
}

@MainActor
final class VideoCellHostTests: XCTestCase {
    private let descriptor = VideoDescriptor(
        url: URL(string: "https://example.com/v.mp4"), autoplayThreshold: 0.6, muted: true,
        loopEnabled: false, layoutHash: 0, appearanceHash: 0, cornerRadius: 12)

    private func makeHost() -> VideoCellHost {
        let host = VideoCellHost(container: CALayer(), descriptor: descriptor)
        host.update(descriptor: descriptor, size: CGSize(width: 160, height: 90))
        return host
    }

    private func image() -> CGImage? {
        let ctx = CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return ctx?.makeImage()
    }

    func testLayerOrderIsBackgroundPlayerPoster() {
        let host = makeHost()
        let player = AVPlayerLayer()
        host.installPlayerLayer(player)
        let order = host.container.sublayers ?? []
        XCTAssertTrue(order.count == 3 && order[0] === host.backgroundLayer
            && order[1] === player && order[2] === host.posterLayer)
    }

    func testPosterVisibleBeforeReadyHiddenAfterReady() {
        let host = makeHost()
        host.setPoster(image())
        let player = AVPlayerLayer()
        host.installPlayerLayer(player)
        XCTAssertEqual(host.posterLayer.opacity, 1)
        XCTAssertFalse(host.isPlayerReady)
        host.playerLayerDidBecomeReady(player)
        XCTAssertEqual(host.posterLayer.opacity, 0)
        XCTAssertNotNil(host.posterLayer.contents, "hiding must not drop the poster pixels")
    }

    func testReadyFromAnotherLayerIsIgnored() {
        let host = makeHost()
        host.installPlayerLayer(AVPlayerLayer())
        host.playerLayerDidBecomeReady(AVPlayerLayer())
        XCTAssertEqual(host.posterLayer.opacity, 1)
    }

    func testDetachShowsPosterBeforeRemovingPlayerLayer() {
        let host = makeHost()
        host.setPoster(image())
        let probe = ProbeLayer()
        probe.poster = host.posterLayer
        host.installPlayerLayer(probe)
        host.playerLayerDidBecomeReady(probe)
        XCTAssertEqual(host.posterLayer.opacity, 0)
        host.removePlayerLayer(probe)
        XCTAssertEqual(probe.posterOpacityAtRemoval, 1, "poster must already be visible when the player layer goes")
        XCTAssertNil(probe.superlayer)
        XCTAssertNotNil(host.posterLayer.contents)
    }

    func testReattachKeepsPosterUntilReadyAgain() {
        let host = makeHost()
        host.setPoster(image())
        let first = AVPlayerLayer()
        host.installPlayerLayer(first)
        host.playerLayerDidBecomeReady(first)
        host.removePlayerLayer(first)
        let second = AVPlayerLayer()
        host.installPlayerLayer(second)
        XCTAssertEqual(host.posterLayer.opacity, 1, "no black frame between detach and re-attach")
        host.playerLayerDidBecomeReady(second)
        XCTAssertEqual(host.posterLayer.opacity, 0)
    }

    func testResetForNewItemDropsPosterAndPlayer() {
        let host = makeHost()
        host.setPoster(image())
        let player = AVPlayerLayer()
        host.installPlayerLayer(player)
        host.playerLayerDidBecomeReady(player)
        host.resetForNewItem()
        XCTAssertNil(host.posterLayer.contents)
        XCTAssertEqual(host.posterLayer.opacity, 1)
        XCTAssertNil(player.superlayer)
    }

    func testNoHostLayerRoundsCorners() {
        let host = makeHost()
        host.installPlayerLayer(AVPlayerLayer())
        for layer in [host.backgroundLayer, host.posterLayer] {
            XCTAssertEqual(layer.cornerRadius, 0)
            XCTAssertFalse(layer.masksToBounds)
        }
        XCTAssertEqual(host.container.cornerRadius, 0)
    }

    func testFramesFollowSizeIncludingInstalledPlayer() {
        let host = makeHost()
        let player = AVPlayerLayer()
        host.installPlayerLayer(player)
        host.update(descriptor: descriptor, size: CGSize(width: 200, height: 50))
        let expected = CGRect(x: 0, y: 0, width: 200, height: 50)
        XCTAssertEqual(host.posterLayer.frame, expected)
        XCTAssertEqual(host.backgroundLayer.frame, expected)
        XCTAssertEqual(player.frame, expected)
    }
}
#endif
