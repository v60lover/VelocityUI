// FeedNodeAnimationTests.swift

#if canImport(UIKit)
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class FeedNodeAnimationTests: XCTestCase {
    struct Post: Identifiable, Sendable {
        let id: Int
        var likeTaps = 0
    }

    private let heartIndex = 2

    private func makeFeed() -> FeedScrollView<Post> {
        let dc = DimensionCache()
        let videoPrep = VideoPreparationActor()
        let env = RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(dimensionCache: dc), gifActor: GIFActor(),
            videoController: VideoController(videoPreparation: videoPrep),
            videoPreparation: videoPrep, bitmapCache: BitmapCache()
        )
        let feed = FeedScrollView<Post>(environment: env, frame: CGRect(x: 0, y: 0, width: 375, height: 812))
        feed.cellBuilder = { post in
            VStackNode(alignment: .leading, spacing: 4) {
                TextNode("Post \(post.id)")
                AsyncImageNode(url: nil, aspectRatio: 1)
                    .frame(width: 24, height: 24)
                    .animation(.pulse(), trigger: post.likeTaps)
            }
        }
        return feed
    }

    /// Lays out until every visible cell has committed fragments, so node layers exist.
    private func settle(_ feed: FeedScrollView<Post>) async {
        feed.layoutSubviews()
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline, feed.visibleCells.keys.contains(where: { feed.workingRange.entry(at: $0) == nil }) {
            await Task.yield()
            feed.layoutSubviews()
        }
    }

    private func pulse(in feed: FeedScrollView<Post>, at index: Int) throws -> CAAnimation? {
        let cell = try XCTUnwrap(feed.visibleCells[index])
        let identity = try XCTUnwrap(cell.layerIdentityByFragmentID[heartIndex])
        return try XCTUnwrap(cell.sublayers[identity]).animation(forKey: RenderCell.nodeAnimationKey)
    }

    private func committedFeed(count: Int = 5) async throws -> FeedScrollView<Post> {
        let feed = makeFeed()
        feed.items = (0..<count).map { Post(id: $0) }
        await settle(feed)
        XCTAssertNotNil(feed.visibleCells[0])
        return feed
    }

    func testScrollingIntoViewDoesNotPlay() async throws {
        let feed = try await committedFeed()
        for index in feed.visibleCells.keys { XCTAssertNil(try pulse(in: feed, at: index)) }
    }

    /// A trigger-only change leaves every hash equal, so it reaches the player through
    /// `itemsDidChange`'s "nothing changed" early return.
    func testTriggerChangePlaysOnlyOnThatItem() async throws {
        let feed = try await committedFeed()
        var items = feed.items
        items[0].likeTaps = 1
        feed.items = items
        feed.layoutSubviews()
        XCTAssertNotNil(try pulse(in: feed, at: 0))
        XCTAssertNil(try pulse(in: feed, at: 1))
    }

    func testScrollBackAfterAPlayDoesNotReplay() async throws {
        let feed = try await committedFeed(count: 80)
        var items = feed.items
        items[0].likeTaps = 1
        feed.items = items
        feed.layoutSubviews()
        XCTAssertNotNil(try pulse(in: feed, at: 0))

        feed.contentOffset.y = feed.contentSize.height - feed.bounds.height
        await settle(feed)
        XCTAssertNil(feed.visibleCells[0], "item 0 must leave the screen")

        feed.contentOffset.y = 0
        await settle(feed)
        XCTAssertNil(try pulse(in: feed, at: 0))
    }
}
#endif
