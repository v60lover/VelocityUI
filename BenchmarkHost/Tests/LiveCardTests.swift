// LiveCardTests.swift

import XCTest
@testable import BenchmarkHost

final class LiveCardTests: XCTestCase {
    private let items = BenchmarkDataset.generate(count: 12)

    func testEveryFourthCardHasASpinnerAndIdsArePreserved() {
        let cards = LiveCard.make(items)
        XCTAssertEqual(cards.map(\.id), items.map(\.id))
        XCTAssertEqual(cards.indices.filter { cards[$0].hasSpinner }, [0, 4, 8])
    }

    func testLikingBumpsTheBurstTriggerButUnlikingDoesNot() {
        var card = LiveCard.make(items)[1]
        let likes = card.likes
        card.toggleLike()
        XCTAssertTrue(card.liked)
        XCTAssertEqual(card.likes, likes + 1)
        XCTAssertEqual(card.likeTaps, 1)
        card.toggleLike()
        XCTAssertFalse(card.liked)
        XCTAssertEqual(card.likes, likes)
        XCTAssertEqual(card.likeTaps, 1, "unlike plays no burst")
        card.toggleLike()
        XCTAssertEqual(card.likeTaps, 2)
    }

    func testShareTapsTakePartInEquality() {
        let card = LiveCard.make(items)[0]
        var shared = card
        shared.shareTaps += 1
        XCTAssertNotEqual(card, shared, "a share tap must reach the feed as a changed item")
    }

    func testSavedTakesPartInEquality() {
        let card = LiveCard.make(items)[0]
        var saved = card
        saved.saved.toggle()
        XCTAssertNotEqual(card, saved, "a save toggle must reach the feed as a changed item")
    }
}
