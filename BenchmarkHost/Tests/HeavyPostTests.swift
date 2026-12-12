// HeavyPostTests.swift

import XCTest
@testable import BenchmarkHost

final class HeavyPostTests: XCTestCase {
    func testHeavyPostsAreTheSameOnEveryRun() {
        XCTAssertEqual(PostDataset.generate(count: 100, heavy: true), PostDataset.generate(count: 100, heavy: true))
    }

    func testThePostCellDataIsUnchanged() {
        for post in PostDataset.generate(count: 100) {
            XCTAssertTrue(post.shelf.isEmpty, "post \(post.id)")
            XCTAssertTrue(post.reactions.isEmpty, "post \(post.id)")
        }
    }

    func testAShelfReplacesThePhotosAndVideoOfPostsThatHadMedia() {
        let light = PostDataset.generate(count: 200)
        let heavy = PostDataset.generate(count: 200, heavy: true)
        for (l, h) in zip(light, heavy) {
            XCTAssertEqual(h.shelf.isEmpty, l.media.isEmpty && l.video == nil, "post \(l.id)")
            XCTAssertTrue(h.media.isEmpty, "post \(l.id)")
            XCTAssertNil(h.video, "post \(l.id)")
            XCTAssertEqual(h.authorName, l.authorName)
            XCTAssertEqual(h.likes, l.likes)
        }
    }

    func testShelvesHoldSixToTenCardsAlternatingPhotoAndVideo() {
        let shelves = PostDataset.generate(count: 200, heavy: true).map(\.shelf).filter { !$0.isEmpty }
        XCTAssertFalse(shelves.isEmpty)
        for shelf in shelves {
            XCTAssertTrue((6...10).contains(shelf.count), "\(shelf.count) cards")
            for (k, card) in shelf.enumerated() {
                switch card.content {
                case .photo: XCTAssertEqual(k % 2, 0, "card \(k) should be a photo")
                case .video(let v):
                    XCTAssertEqual(k % 2, 1, "card \(k) should be a video")
                    XCTAssertTrue(v.url.isFileURL, "shelf videos play from local files")
                }
            }
        }
    }

    func testEveryHeavyPostHasTenReactionsInTwoRows() {
        for post in PostDataset.generate(count: 50, heavy: true) {
            XCTAssertEqual(post.reactions.count, HeavyStyle.reactionCount)
            XCTAssertEqual(HeavyStyle.reactionRows(post.reactions).map(\.count), [5, 5])
        }
    }

    /// Chips are fixed-size boxes: a label wider than the box would be cut differently per runtime.
    func testReactionLabelsFitTheirChips() {
        for reaction in PostDataset.generate(count: 50, heavy: true).flatMap(\.reactions) {
            let width = HeavyStyle.chipAttributed(reaction).size().width
            XCTAssertLessThan(width, HeavyStyle.chipSize.width - 4, reaction.label)
        }
    }

    func testRichSpansCoverValidRangesAndMixEveryKind() {
        var kinds = Set<String>()
        for post in PostDataset.generate(count: 100, heavy: true) {
            let length = post.body.utf16.count
            for span in post.spans {
                XCTAssertLessThanOrEqual(span.location + span.length, length, "post \(post.id)")
                kinds.insert("\(span.kind)")
            }
        }
        XCTAssertEqual(kinds, ["mention", "hashtag", "link", "bold", "italic", "code"])
    }

    func testTheCodeFontIsInstalled() {
        XCTAssertNotNil(UIFont(name: HeavyStyle.codeFamily, size: 14), "VelocityUI would fall back to the system font")
    }
}
