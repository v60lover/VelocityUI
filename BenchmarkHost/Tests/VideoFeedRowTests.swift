// VideoFeedRowTests.swift

import XCTest
@testable import BenchmarkHost

final class VideoFeedRowTests: XCTestCase {
    /// A poster stands in for the clip until its first frame renders, so it must show that clip.
    /// A feed photo as poster reads on device as another cell's picture, then a swap.
    func testNoClipUsesAFeedPhotoAsItsPoster() {
        let items = BenchmarkDataset.generate(count: 40)
        let photos = Set(items.map(\.imageURL))
        var clips: [VideoClip] = []
        for row in VideoFeedRow.mix(items) {
            switch row {
            case .video(_, let clip, _): clips.append(clip)
            case .shelf(_, let shelfClips): clips += shelfClips
            case .image: break
            }
        }
        XCTAssertFalse(clips.isEmpty)
        let borrowed = clips.compactMap(\.posterURL).filter(photos.contains)
        XCTAssertEqual(borrowed, [], "clips use unrelated feed photos as posters")
    }
}
