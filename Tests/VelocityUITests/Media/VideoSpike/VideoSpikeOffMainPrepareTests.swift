// VideoSpikeOffMainPrepareTests.swift

import AVFoundation
import XCTest

private func requireSendable<T: Sendable>(_: T.Type) {}

/// Models the VideoPreparationActor split: asset loaded off-main, AVPlayerItem built on the main actor.
private actor SpikePreparer {
    func prepare(_ url: URL) async throws -> (asset: AVURLAsset, offMain: Bool) {
        let asset = AVURLAsset(url: url)
        let (playable, tracks) = try await asset.load(.isPlayable, .tracks)
        guard playable, !tracks.isEmpty else { throw URLError(.cannotDecodeContentData) }
        return (asset, pthread_main_np() == 0)
    }
}

/// Spike VelocityUI-ns55.1 Q2 (Sendable result). The requireSendable call below fails to compile
/// if AVURLAsset is not Sendable in this SDK.
final class VideoSpikeOffMainPrepareTests: XCTestCase {
    func testAVURLAssetIsSendableAndCrossesActorBoundary() async throws {
        requireSendable(AVURLAsset.self)
        let url = try await VideoSpikeSupport.makeFixture(name: "offmain")
        let result = try await SpikePreparer().prepare(url)
        XCTAssertTrue(result.offMain, "load ran off the main thread")
        let item = await MainActor.run { AVPlayerItem(asset: result.asset) }
        let player = await MainActor.run { () -> AVPlayer in
            let p = AVPlayer(playerItem: item)
            p.isMuted = true
            return p
        }
        let status = await MainActor.run { player.currentItem?.asset === result.asset }
        XCTAssertTrue(status)
    }
}
