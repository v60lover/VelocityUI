// VideoFeedRowTests.swift

import XCTest
@testable import BenchmarkHost

final class VideoFeedRowTests: XCTestCase {
    private let items = BenchmarkDataset.generate(count: 60)

    /// A poster stands in for the clip until its first frame renders, so it must show that clip.
    /// A feed photo as poster reads on device as another cell's picture, then a swap.
    func testNoClipUsesAFeedPhotoAsItsPoster() {
        let photos = Set(items.map(\.imageURL))
        let clips = VideoFeedRow.mix(items).compactMap { tile -> VideoClip? in
            if case .video(_, let clip) = tile { return clip }
            return nil
        }
        XCTAssertFalse(clips.isEmpty)
        let borrowed = clips.compactMap(\.posterURL).filter(photos.contains)
        XCTAssertEqual(borrowed, [], "clips use unrelated feed photos as posters")
    }

    /// Every full block of 15 tiles holds 3 or 4 videos, and every photo appears once, in order.
    func testEachBlockHoldsThreeOrFourVideosAndKeepsAllPhotos() {
        let tiles = VideoFeedRow.mix(items)
        let fullBlocks = tiles.count / VideoFeedRow.blockSize
        XCTAssertGreaterThan(fullBlocks, 0)
        for block in 0..<fullBlocks {
            let slice = tiles[(block * VideoFeedRow.blockSize)..<((block + 1) * VideoFeedRow.blockSize)]
            let videos = slice.filter { if case .video = $0 { return true }; return false }.count
            XCTAssertTrue((3...4).contains(videos), "block \(block) has \(videos) videos")
        }
        let photoIDs = tiles.compactMap { tile -> Int? in
            if case .image(let item) = tile { return item.id }
            return nil
        }
        XCTAssertEqual(photoIDs, items.map(\.id))
        XCTAssertEqual(Set(tiles.map(\.id)).count, tiles.count, "tile ids must be unique")
    }

    /// The same seed gives the same grid, so the demo looks the same on every launch.
    func testLayoutIsStableForASeed() {
        XCTAssertEqual(VideoFeedRow.mix(items), VideoFeedRow.mix(items))
    }
}
