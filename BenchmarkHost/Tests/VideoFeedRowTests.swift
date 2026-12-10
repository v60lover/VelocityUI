// VideoFeedRowTests.swift

import XCTest
@testable import BenchmarkHost

final class VideoFeedRowTests: XCTestCase {
    private let items = BenchmarkDataset.generate(count: 60)
    private let gifs = (0..<3).map { URL(fileURLWithPath: "/tmp/feed-gif-\($0).gif") }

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
        XCTAssertEqual(VideoFeedRow.mix(items, gifs: gifs), VideoFeedRow.mix(items, gifs: gifs))
    }

    /// With GIFs, every full block also holds exactly 2 GIFs on their own spots; videos and the
    /// photo order are unchanged in kind, and GIFs cycle the fixture list.
    func testEachBlockAlsoHoldsTwoGIFsWhenGIFsAreGiven() {
        let tiles = VideoFeedRow.mix(items, gifs: gifs)
        let fullBlocks = tiles.count / VideoFeedRow.blockSize
        XCTAssertGreaterThan(fullBlocks, 0)
        for block in 0..<fullBlocks {
            let slice = tiles[(block * VideoFeedRow.blockSize)..<((block + 1) * VideoFeedRow.blockSize)]
            let count = { (match: (VideoFeedRow) -> Bool) in slice.filter(match).count }
            XCTAssertEqual(count { if case .gif = $0 { return true }; return false }, VideoFeedRow.gifsPerBlock, "block \(block)")
            XCTAssertTrue((3...4).contains(count { if case .video = $0 { return true }; return false }), "block \(block)")
        }
        let photoIDs = tiles.compactMap { tile -> Int? in
            if case .image(let item) = tile { return item.id }
            return nil
        }
        XCTAssertEqual(photoIDs, items.map(\.id), "every photo once, in order")
        let gifURLs = tiles.compactMap { tile -> URL? in
            if case .gif(_, let url) = tile { return url }
            return nil
        }
        XCTAssertEqual(gifURLs, gifURLs.indices.map { gifs[$0 % gifs.count] })
        XCTAssertEqual(Set(tiles.map(\.id)).count, tiles.count, "tile ids must be unique")
    }

    /// No GIFs keeps the exact video-only layout the demo had before GIFs existed.
    func testNoGIFsKeepsTheVideoOnlyLayout() {
        XCTAssertFalse(VideoFeedRow.mix(items).contains { if case .gif = $0 { return true }; return false })
    }

    /// Nearby shuffle only reorders tiles inside each group, so every tile stays in its group.
    func testNearbyShuffleKeepsEachTileInItsGroup() {
        let tiles = VideoFeedRow.mix(items)
        let shuffled = VideoFeedRow.shuffledNearby(tiles, round: 1, groupSize: 12)
        XCTAssertNotEqual(shuffled.map(\.id), tiles.map(\.id), "the order must change")
        for start in stride(from: 0, to: tiles.count, by: 12) {
            let group = start..<min(start + 12, tiles.count)
            XCTAssertEqual(Set(shuffled[group].map(\.id)), Set(tiles[group].map(\.id)), "group at \(start)")
        }
        XCTAssertEqual(VideoFeedRow.shuffledNearby(tiles, round: 1).map(\.id), shuffled.map(\.id), "seeded")
    }

    /// Tall videos sit first or third in their row, alternating, one every 13 tiles (5 rows), so
    /// the span grid puts them in the left and right column in turn; every photo appears once.
    func testTallVideosAlternateLeftAndRightAndKeepAllPhotos() {
        let tiles = VideoFeedRow.tallVideoMix(items)
        let videoSlots = tiles.indices.filter { if case .video = tiles[$0] { return true }; return false }
        XCTAssertGreaterThan(videoSlots.count, 2)
        for (n, index) in videoSlots.enumerated() {
            XCTAssertEqual(index, n * 13 + (n.isMultiple(of: 2) ? 0 : 2), "video \(n)")
        }
        let photos = tiles.compactMap { tile -> Int? in
            if case .image(let item) = tile { return item.id }
            return nil
        }
        XCTAssertEqual(photos, items.map(\.id))
    }

    /// Every third card is live and tag rows vary in length, so the demo shows rows that wrap
    /// zero, one and several times.
    func testTagCardsMixLiveVideosAndVaryTagCounts() {
        let cards = TagCard.make(items)
        XCTAssertEqual(cards.map(\.id), items.map(\.id))
        for (i, card) in cards.enumerated() {
            if case .live = card.media { XCTAssertEqual(i % 3, 1, "card \(i)") } else { XCTAssertNotEqual(i % 3, 1, "card \(i)") }
        }
        let counts = Set(cards.map(\.tags.count))
        XCTAssertEqual(counts, Set(1...9))
    }
}
