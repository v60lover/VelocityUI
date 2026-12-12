// ScrollAnchorTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

/// Inserting or removing items above the viewport keeps what the user reads in place, both right
/// after the change and after the new items get their measured heights.
@MainActor
final class ScrollAnchorTests: XCTestCase {
    private struct Post: Identifiable, Sendable {
        let id: Int
    }

    /// Varied, multi-line text so estimated and measured heights differ.
    private static func text(for id: Int) -> String {
        String(repeating: "Post \(id) has some words to wrap. ", count: 1 + abs(id) % 7)
    }

    private func makeFeed(count: Int) async -> FeedScrollView<Post> {
        let feed = FeedScrollView<Post>(
            environment: RenderEnvironment(),
            frame: CGRect(x: 0, y: 0, width: 390, height: 800),
            warmWindow: .items(ahead: 200, behind: 200),
            estimatedItemHeight: 300
        )
        feed.itemEquals = { $0.id == $1.id }
        feed.cellBuilder = { post in TextNode(Self.text(for: post.id)) }
        feed.items = (0..<count).map { Post(id: $0) }
        await settle(feed)
        return feed
    }

    private func settle(_ feed: FeedScrollView<Post>) async {
        feed.layoutSubviews()
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline,
              !(feed.estimatedIndices.isEmpty && feed._pendingFragmentIndicesCount == 0) {
            await feed.pipeline.waitForCurrentPrefetch()
            await Task.yield()
            feed.layoutSubviews()
        }
    }

    private func screenY(_ feed: FeedScrollView<Post>, item id: Int) throws -> CGFloat {
        let index = try XCTUnwrap(feed.items.firstIndex { $0.id == id })
        return feed.resolvedFrames[index].minY - feed.contentOffset.y
    }

    private func scroll(_ feed: FeedScrollView<Post>, toItem index: Int) async {
        feed.contentOffset.y = feed.resolvedFrames[index].minY - 40
        await settle(feed)
    }

    func testPrependAboveTheViewportKeepsTheReadPostInPlace() async throws {
        let feed = await makeFeed(count: 40)
        await scroll(feed, toItem: 20)
        let before = try screenY(feed, item: 20)

        feed.items = [Post(id: -1), Post(id: -2), Post(id: -3)] + feed.items
        feed.layoutSubviews()
        XCTAssertEqual(try screenY(feed, item: 20), before, accuracy: 0.5, "Right after the insert")
        XCTAssertFalse(feed.estimatedIndices.isEmpty, "The new posts start with estimated heights")

        await settle(feed)
        XCTAssertEqual(try screenY(feed, item: 20), before, accuracy: 0.5,
                       "After the new posts get their measured heights")
        await drainFeedWork(feed)
    }

    func testRemovingAPostAboveKeepsTheReadPostInPlace() async throws {
        let feed = await makeFeed(count: 40)
        await scroll(feed, toItem: 20)
        let before = try screenY(feed, item: 20)

        feed.items = feed.items.filter { $0.id != 5 && $0.id != 6 }
        await settle(feed)
        XCTAssertEqual(try screenY(feed, item: 20), before, accuracy: 0.5)
        await drainFeedWork(feed)
    }

    func testAtTheTopNewPostsShowInsteadOfBeingHiddenAbove() async throws {
        let feed = await makeFeed(count: 10)
        let restingOffset = feed.contentOffset.y

        feed.items = [Post(id: -1)] + feed.items
        await settle(feed)
        XCTAssertEqual(feed.contentOffset.y, restingOffset, accuracy: 0.5, "The offset must not follow the old first post")
        XCTAssertEqual(feed.resolvedFrames[0].minY, 0, "The new post is the first thing on screen")
        await drainFeedWork(feed)
    }

    func testAnEstimateAboveTheViewportRefiningDoesNotMoveTheVisibleContent() async throws {
        let feed = await makeFeed(count: 40)
        await scroll(feed, toItem: 20)
        let before = try screenY(feed, item: 20)
        // Fake a stale estimate above the viewport, as left behind by an insert there.
        let index = 10
        feed.estimatedIndices.insert(index)
        let real = feed.resolvedFrames[index].height
        let delta = feed.refineFrame(at: index, newHeight: real + 120)
        feed.applyContentHeightDelta(delta)
        feed.contentOffset.y += delta
        XCTAssertEqual(try screenY(feed, item: 20), before, accuracy: 0.5, "Setup keeps the anchor")

        feed.refineKnownFrames()
        XCTAssertEqual(feed.resolvedFrames[index].height, real, accuracy: 0.5, "The estimate refined back")
        XCTAssertEqual(try screenY(feed, item: 20), before, accuracy: 0.5,
                       "Refining a height above the viewport must move the offset with it")
        await drainFeedWork(feed)
    }
}
#endif
