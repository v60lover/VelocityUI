// ItemAnimationTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

private struct AnimItem: Identifiable, Sendable, Equatable {
    let id: Int
}

private struct AnimCell: RenderView {
    let item: AnimItem
    var renderBody: AsyncImageNode { AsyncImageNode(url: nil, aspectRatio: 1.0) }
}

/// Inserted items fade in, removed ones fade out before going back to the pool, neighbours slide,
/// and nothing off screen animates.
@MainActor
final class ItemAnimationTests: XCTestCase {
    private struct Post: Identifiable, Sendable {
        let id: Int
    }

    private static let keys = ["velocity.itemSlide", "velocity.itemFadeIn", "velocity.itemFadeOut"]

    // MARK: - The plan

    func testAMoveIsChosenFromTheOldAndNewScreenPositions() {
        XCTAssertEqual(itemMove(oldScreenY: nil, newScreenY: 100, height: 50, viewportHeight: 800), .fadeIn)
        XCTAssertNil(itemMove(oldScreenY: nil, newScreenY: 900, height: 50, viewportHeight: 800),
                     "A new item below the viewport must not animate")
        XCTAssertEqual(itemMove(oldScreenY: 300, newScreenY: 100, height: 50, viewportHeight: 800), .slide(dy: 200))
        XCTAssertEqual(itemMove(oldScreenY: 900, newScreenY: 700, height: 50, viewportHeight: 800), .slide(dy: 200),
                       "Sliding in from below the viewport animates")
        XCTAssertNil(itemMove(oldScreenY: 1200, newScreenY: 900, height: 50, viewportHeight: 800),
                     "Off screen before and after: no animation")
        XCTAssertNil(itemMove(oldScreenY: 100, newScreenY: 100.2, height: 50, viewportHeight: 800),
                     "An item that didn't move (content-only change) must not slide")
    }

    // MARK: - The feed

    private func makeFeed(count: Int = 80) async -> FeedScrollView<Post> {
        let feed = FeedScrollView<Post>(
            environment: RenderEnvironment(),
            frame: CGRect(x: 0, y: 0, width: 390, height: 800),
            warmWindow: .items(ahead: 200, behind: 200),
            estimatedItemHeight: 120
        )
        feed.itemEquals = { $0.id == $1.id }
        feed.cellBuilder = { post in TextNode("Post \(post.id) with a line of text") }
        feed.items = (0..<count).map { Post(id: $0) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        feed.layoutSubviews()
        while ContinuousClock.now < deadline,
              feed.estimatedIndices.contains(where: { $0 < 30 }) || feed._pendingFragmentIndicesCount > 0 {
            await feed.pipeline.waitForCurrentPrefetch()
            await Task.yield()
            feed.layoutSubviews()
        }
        return feed
    }

    private func change(_ feed: FeedScrollView<Post>, animated: Bool = true, to items: [Post]) {
        feed.itemAnimation.next = animated ? FeedItemAnimation.default.duration : nil
        feed.items = items
        feed.layoutSubviews()
    }

    private func animationKeys(_ feed: FeedScrollView<Post>) -> [String] {
        feed.layer.sublayers?.flatMap { $0.animationKeys() ?? [] }.filter { Self.keys.contains($0) } ?? []
    }

    private func cell(_ feed: FeedScrollView<Post>, item id: Int) throws -> RenderCell {
        try XCTUnwrap(feed.visibleCells.values.first { $0.currentItemID == AnyHashable(id) })
    }

    func testARemovedVisibleCellFadesOutAndIsNotReusedUntilDone() async throws {
        let feed = await makeFeed()
        let removed = try cell(feed, item: 2)
        let below = try cell(feed, item: 3)

        change(feed, to: feed.items.filter { $0.id != 2 })
        XCTAssertTrue(removed.layer.superlayer === feed.layer, "The removed cell stays on screen while it fades")
        XCTAssertNotNil(removed.layer.animation(forKey: "velocity.itemFadeOut"))
        XCTAssertNotNil(below.layer.animation(forKey: "velocity.itemSlide"), "The post below slides up")

        let dequeued = (0..<8).map { _ in feed.dequeue(kind: .standard) }
        XCTAssertFalse(dequeued.contains { $0 === removed }, "The pool must not hand out a cell mid-fade")
        dequeued.forEach { feed.returnToPool($0) }

        feed.finishDeparture(of: removed)
        XCTAssertNil(removed.layer.superlayer, "After the fade the cell leaves the screen")
        XCTAssertEqual(removed.layer.opacity, 1, "It returns to the pool fully opaque")
        let reused = (0..<8).map { _ in feed.dequeue(kind: .standard) }
        XCTAssertTrue(reused.contains { $0 === removed }, "Once the fade is done the cell is back in the pool")
        await drainFeedWork(feed)
    }

    func testAnInsertOnScreenFadesInAndPushesTheRestDown() async throws {
        let feed = await makeFeed()
        let first = try cell(feed, item: 0)

        change(feed, to: [Post(id: -1)] + feed.items)
        XCTAssertNotNil(try cell(feed, item: -1).layer.animation(forKey: "velocity.itemFadeIn"))
        XCTAssertNotNil(first.layer.animation(forKey: "velocity.itemSlide"))
        await drainFeedWork(feed)
    }

    func testAChangeOffScreenAddsNoAnimation() async throws {
        let feed = await makeFeed()
        XCTAssertGreaterThan(feed.resolvedFrames[75].minY, feed.bounds.height * 2, "Precondition: item 75 is far below")
        change(feed, to: feed.items.filter { $0.id != 75 })
        XCTAssertEqual(animationKeys(feed), [], "Removing an item far below the viewport animates nothing")
        XCTAssertTrue(feed.itemAnimation.departing.isEmpty)
        await drainFeedWork(feed)
    }

    func testAnUnanimatedUpdateIsInstant() async throws {
        let feed = await makeFeed()
        let removed = try cell(feed, item: 2)

        change(feed, animated: false, to: feed.items.filter { $0.id != 2 })
        XCTAssertFalse(removed.layer.superlayer != nil && removed.currentItemID == AnyHashable(2),
                       "Without animation the removed post leaves the screen at once")
        XCTAssertEqual(animationKeys(feed), [])
        await drainFeedWork(feed)
    }

    // MARK: - AsyncFeed

    func testAsyncFeedAnimatesByDefaultAndCanOptOut() {
        let env = RenderEnvironment()
        let feed = AsyncFeed<AnimItem, AnimCell>(items: [AnimItem(id: 1)], environment: env) { AnimCell(item: $0) }
        let coordinator = feed.makeCoordinator()
        let view = feed._testMakeUIView(coordinator: coordinator)

        let next = AsyncFeed<AnimItem, AnimCell>(items: [AnimItem(id: 1), AnimItem(id: 2)], environment: env) {
            AnimCell(item: $0)
        }
        next._testUpdateUIView(uiView: view, coordinator: coordinator, animate: true)
        XCTAssertEqual(view.itemAnimation.next, FeedItemAnimation.default.duration, "On by default")

        let instant = AsyncFeed<AnimItem, AnimCell>(items: [AnimItem(id: 1)], environment: env) { AnimCell(item: $0) }
        instant._testUpdateUIView(uiView: view, coordinator: coordinator, animate: false)
        XCTAssertNil(view.itemAnimation.next, "An update with animations disabled is instant")

        let optedOut = next.itemAnimation(nil)
        optedOut._testUpdateUIView(uiView: view, coordinator: coordinator, animate: true)
        XCTAssertNil(view.itemAnimation.next, ".itemAnimation(nil) turns it off for the feed")
        AsyncFeed<AnimItem, AnimCell>.dismantleUIView(view, coordinator: coordinator)
    }
}
#endif
