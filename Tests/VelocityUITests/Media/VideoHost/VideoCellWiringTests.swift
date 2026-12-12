// VideoCellWiringTests.swift

#if canImport(UIKit)
import AVFoundation
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

/// Cell-level video behaviour: poster paint, recycle isolation, registration pairing.
@MainActor
final class VideoCellWiringTests: XCTestCase {
    private var fixture: URL!

    override func setUp() async throws {
        fixture = try await VideoSpikeSupport.makeFixture(name: "cell", frames: 60)
    }

    private func descriptor(radius: CGFloat = 0) -> VideoDescriptor {
        VideoDescriptor(
            url: fixture, autoplayThreshold: 0.6, muted: true, loopEnabled: false,
            layoutHash: 1, appearanceHash: 1, aspectRatio: 16.0 / 9, cornerRadius: radius)
    }

    private func fragment(_ d: VideoDescriptor) -> Fragment {
        Fragment(id: 0, content: .video(d), frame: CGRect(x: 0, y: 0, width: 160, height: 90))
    }

    private func solidImage() throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        return try XCTUnwrap(ctx.makeImage())
    }

    private let clock = VideoRig.StateBox()

    private func makeController() -> VideoController {
        let clock = self.clock
        return VideoController(
            videoPreparation: VideoPreparationActor(), maxAttached: 3, audioPolicy: .leaveAlone,
            notificationCenter: NotificationCenter(), configuration: .init(),
            signals: VideoPlaybackSignals { true }, scheduling: .manual, now: { clock.time },
            audioConfigurator: RecordingAudioConfigurator())
    }

    private func alpha(of image: CGImage, x: Int, y: Int) -> UInt8 {
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return pixel[3]
    }

    // MARK: - Poster

    func testSynchronousPosterPaintsHostAndFirstPaintIsPlaceholderWhenAbsent() throws {
        let cell = RenderCell()
        cell.layer.frame = CGRect(x: 0, y: 0, width: 160, height: 90)
        cell.applyLayout([fragment(descriptor())], synchronousContent: [:])
        let host = try XCTUnwrap(cell.videoHosts[0])
        XCTAssertNil(host.posterLayer.contents, "no poster and no thumbnail: background only")
        cell.applyLayout([fragment(descriptor())], synchronousContent: [0: try solidImage()])
        XCTAssertNotNil(host.posterLayer.contents)
        XCTAssertEqual(cell.contentLayer.opacity, 1, "a video cell reveals without waiting for an image")
    }

    func testGeneratedPosterIsBGRAAndRoundedAtDecode() async throws {
        let prep = VideoPreparationActor()
        let poster = await prep.poster(
            for: fixture, targetSize: CGSize(width: 160, height: 90), scale: 2,
            contentMode: .fill, cornerRadius: 12)
        let image = try XCTUnwrap(poster)
        XCTAssertTrue(isBGRA8888(image))
        XCTAssertEqual(alpha(of: image, x: 0, y: 0), 0, "corner pixel is clipped at decode")
        XCTAssertEqual(alpha(of: image, x: image.width / 2, y: image.height / 2), 255)
    }

    func testDispatcherDeliversGeneratedPosterToHost() async throws {
        let env = RenderEnvironment()
        let dispatcher = MediaDispatcher(
            imageActor: env.imageActor, visibleBlockStore: env.visibleBlockStore, bitmapCache: env.bitmapCache,
            contentDeliveryObserver: nil, rasterDiagnosticsObserver: nil, videoPreparation: env.videoPreparation)
        let cell = RenderCell()
        cell.layer.frame = CGRect(x: 0, y: 0, width: 160, height: 90)
        let d = descriptor(radius: 12)
        let fragment = fragment(d)
        cell.prepareForReuse(for: "A")
        cell.applyLayout([fragment], synchronousContent: [:])
        dispatcher.spawnMediaFetches(for: cell, fragments: [fragment], itemID: "A", scale: 2)
        let host = try XCTUnwrap(cell.videoHosts[0])
        var spins = 0
        while !host.hasPoster, spins < 200_000 { await Task.yield(); spins += 1 }
        let image = try XCTUnwrap(host.posterLayer.contents) as! CGImage
        XCTAssertTrue(isBGRA8888(image))
        XCTAssertEqual(alpha(of: image, x: 0, y: 0), 0)
        let cached = dispatcher.cachedPoster(for: d, targetSize: fragment.frame.size, scale: 2)
        XCTAssertNotNil(cached, "the synchronous lookup finds the generated poster next time")
    }

    // MARK: - Recycle isolation

    func testRecycleShowsNoForeignPosterOrPlayer() async throws {
        let controller = makeController()
        let cell = RenderCell()
        cell.videoController = controller
        cell.layer.frame = CGRect(x: 0, y: 0, width: 160, height: 90)
        cell.prepareForReuse(for: "A")
        cell.applyLayout([fragment(descriptor())], synchronousContent: [0: try solidImage()])
        let key = BlockKey(itemID: "A", index: 0)
        controller.mediaDidMount(key, kind: .video)
        controller.mediaVisibilityDidChange(key, bucket: 10)
        cell.syncVideoRegistration(nodeIndex: 0, key: key, scale: 2)
        controller.commit()
        await controller._settleFetches()
        clock.time += 0.2
        controller.commit()
        XCTAssertTrue(controller._isAttached(key))
        let host = try XCTUnwrap(cell.videoHosts[0])
        XCTAssertNotNil(host.playerLayer)

        cell.prepareForReuse(for: "B")
        XCTAssertFalse(controller._isRegistered(key), "recycle unregisters")
        XCTAssertFalse(controller._isAttached(key))
        XCTAssertNil(host.playerLayer)
        XCTAssertNil(host.posterLayer.contents, "item A's poster is gone")
        XCTAssertFalse((host.container.sublayers ?? []).contains { $0 is AVPlayerLayer })

        // A late poster for A must not land on B.
        XCTAssertFalse(cell.applyPoster(id: 0, image: try solidImage(), for: "A"))
        XCTAssertNil(host.posterLayer.contents)
    }

    func testSameItemRecycleKeepsPosterAndDropsPlayer() async throws {
        let controller = makeController()
        let cell = RenderCell()
        cell.videoController = controller
        cell.layer.frame = CGRect(x: 0, y: 0, width: 160, height: 90)
        cell.prepareForReuse(for: "A")
        cell.applyLayout([fragment(descriptor())], synchronousContent: [0: try solidImage()])
        let key = BlockKey(itemID: "A", index: 0)
        cell.syncVideoRegistration(nodeIndex: 0, key: key, scale: 2)
        XCTAssertTrue(controller._isRegistered(key))
        let pool = CellPool(placeholderRenderer: DefaultPlaceholderRenderer(), videoController: controller)
        pool.returnToPool(cell)
        XCTAssertFalse(controller._isRegistered(key), "returning to the pool unregisters")
        cell.prepareForReuse(for: "A")
        let host = try XCTUnwrap(cell.videoHosts[0])
        XCTAssertNotNil(host.posterLayer.contents, "same item: poster stays, no flash")
        XCTAssertEqual(host.posterLayer.opacity, 1)
    }

    func testRegisterIsIdempotentAndReRegistersAfterDescriptorChange() throws {
        let controller = makeController()
        let cell = RenderCell()
        cell.videoController = controller
        cell.layer.frame = CGRect(x: 0, y: 0, width: 160, height: 90)
        cell.applyLayout([fragment(descriptor())], synchronousContent: [:])
        let key = BlockKey(itemID: "A", index: 0)
        cell.syncVideoRegistration(nodeIndex: 0, key: key, scale: 2)
        cell.syncVideoRegistration(nodeIndex: 0, key: key, scale: 2)
        XCTAssertEqual(controller._registeredKeys, [key])
        let muted = VideoDescriptor(
            url: fixture, autoplayThreshold: 0.6, muted: false, loopEnabled: false,
            layoutHash: 1, appearanceHash: 2, aspectRatio: 16.0 / 9)
        cell.applyLayout([fragment(muted)], synchronousContent: [:])
        XCTAssertNil(cell.videoHosts[0]?.registeredKey, "changed descriptor forces a re-register on the next pass")
        cell.syncVideoRegistration(nodeIndex: 0, key: key, scale: 2)
        XCTAssertEqual(controller._descriptorMuted(key), false)
    }
}
#endif
