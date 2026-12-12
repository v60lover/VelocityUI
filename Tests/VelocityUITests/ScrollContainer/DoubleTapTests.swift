// DoubleTapTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

private struct LikeItem: Identifiable, Sendable, Equatable {
    let id: Int
}

private struct LikeCell: RenderView {
    let item: LikeItem
    var renderBody: AsyncImageNode { AsyncImageNode(url: nil, aspectRatio: 1.0) }
}

/// Double tap is opt-in and never claims a touch on an `.action` node, so buttons stay instant.
@MainActor
final class DoubleTapTests: XCTestCase {
    private struct Post: Identifiable, Sendable {
        let id: Int
    }

    private func makeFeed() -> FeedScrollView<Post> {
        let feed = FeedScrollView<Post>(
            environment: RenderEnvironment(),
            frame: CGRect(x: 0, y: 0, width: 390, height: 800),
            warmWindow: .items(ahead: 10, behind: 10),
            estimatedItemHeight: 300
        )
        feed.itemEquals = { $0.id == $1.id }
        feed.cellBuilder = { post in
            VStackNode {
                TextNode("Post \(post.id) with a caption long enough to leave untagged space")
                IconNode(systemName: "bookmark", size: 24).action("save")
            }
        }
        return feed
    }

    /// Mounts three posts and waits until cell 1 has its measured frame and fragments.
    private func settledFeed() async throws -> (FeedScrollView<Post>, cell: CGRect, text: Fragment, icon: Fragment) {
        let feed = makeFeed()
        feed.items = (0..<3).map { Post(id: $0) }
        feed.layoutSubviews()
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline,
              !(feed.estimatedIndices.isEmpty && feed._pendingFragmentIndicesCount == 0
                && !feed._debugFragments(at: 1).isEmpty) {
            await feed.pipeline.waitForCurrentPrefetch()
            await Task.yield()
            feed.layoutSubviews()
        }
        let cell = try XCTUnwrap(feed.frameMap[1])
        let fragments = feed._debugFragments(at: 1)
        let text = try XCTUnwrap(fragments.first { if case .text = $0.content { true } else { false } })
        let icon = try XCTUnwrap(fragments.first { if case .icon = $0.content { true } else { false } })
        return (feed, cell, text, icon)
    }

    private func point(_ fragment: Fragment, in cell: CGRect) -> CGPoint {
        CGPoint(x: cell.minX + fragment.frame.midX, y: cell.minY + fragment.frame.midY)
    }

    func testDoubleTapOnUntaggedSpaceReportsTheItemOnly() async throws {
        let (feed, cell, text, _) = try await settledFeed()
        var doubleTaps: [(Int, CGRect)] = []
        var singleTaps = 0
        feed.onDoubleTap = { post, frame in doubleTaps.append((post.id, frame)) }
        feed.onTap = { _, _ in singleTaps += 1 }

        feed.handleDoubleTap(at: point(text, in: cell))

        XCTAssertEqual(doubleTaps.map(\.0), [1], "A double tap must reach the item drawn under it")
        XCTAssertEqual(doubleTaps.first?.1, feed.convert(cell, to: nil), "Frame must be the cell in window space")
        XCTAssertEqual(singleTaps, 0, "A double tap must not also fire the single tap")
        await drainFeedWork(feed)
    }

    func testDoubleTapRecognizerRefusesTouchesOnActionNodes() async throws {
        let (feed, cell, text, icon) = try await settledFeed()
        var doubleTaps = 0
        feed.onDoubleTap = { _, _ in doubleTaps += 1 }

        XCTAssertTrue(feed.doubleTapShouldReceive(at: point(text, in: cell)), "Untagged text accepts a double tap")
        XCTAssertFalse(feed.doubleTapShouldReceive(at: point(icon, in: cell)),
                       "A touch on an .action node must not start a double tap")
        XCTAssertFalse(feed.doubleTapShouldReceive(at: CGPoint(x: 10, y: 100_000)), "No item, no double tap")

        feed.handleDoubleTap(at: point(icon, in: cell))
        XCTAssertEqual(doubleTaps, 0, "A double tap on an action node must not fire")
        await drainFeedWork(feed)
    }

    func testRecognizerExistsOnlyWhileAHandlerIsSet() throws {
        let feed = makeFeed()
        let overlay = feed.interactionOverlay
        XCTAssertNil(feed.doubleTapRecognizer, "No handler, no double-tap recognizer")
        let initialSingle = try XCTUnwrap(feed.singleTapRecognizer)

        feed.onDoubleTap = { _, _ in }
        let doubleTap = try XCTUnwrap(feed.doubleTapRecognizer)
        XCTAssertEqual(doubleTap.numberOfTapsRequired, 2)
        XCTAssertTrue(overlay.gestureRecognizers?.contains(doubleTap) == true)
        XCTAssertTrue(feed.singleTapRecognizer === initialSingle, "Setting a handler keeps the single tap")

        feed.onDoubleTap = { _, _ in }
        XCTAssertTrue(feed.doubleTapRecognizer === doubleTap, "Replacing the handler must not reinstall")

        feed.onDoubleTap = nil
        XCTAssertNil(feed.doubleTapRecognizer)
        XCTAssertFalse(overlay.gestureRecognizers?.contains(doubleTap) == true)
        let rebuilt = try XCTUnwrap(feed.singleTapRecognizer)
        XCTAssertFalse(rebuilt === initialSingle, "The single tap is rebuilt without the failure requirement")
        XCTAssertFalse(overlay.gestureRecognizers?.contains(initialSingle) == true)
        XCTAssertEqual(overlay.gestureRecognizers?.filter { $0 is UITapGestureRecognizer }.count, 1)
    }

    func testAsyncFeedModifierInstallsAndRemovesTheRecognizer() {
        let env = RenderEnvironment()
        let items = [LikeItem(id: 1)]
        let plain = AsyncFeed<LikeItem, LikeCell>(items: items, environment: env) { LikeCell(item: $0) }
        var liked: [Int] = []
        let withLike = plain.onDoubleTap { item, _ in liked.append(item.id) }

        let coordinator = withLike.makeCoordinator()
        let view = withLike._testMakeUIView(coordinator: coordinator)
        XCTAssertNotNil(view.doubleTapRecognizer, "The modifier must install the recognizer at mount")
        view.onDoubleTap?(LikeItem(id: 1), .zero)
        XCTAssertEqual(liked, [1], "The view must route to the caller's handler")

        plain._testUpdateUIView(uiView: view, coordinator: coordinator)
        XCTAssertNil(view.doubleTapRecognizer, "Dropping the modifier must remove the recognizer")

        withLike._testUpdateUIView(uiView: view, coordinator: coordinator)
        XCTAssertNotNil(view.doubleTapRecognizer, "Adding it back must reinstall the recognizer")
    }
}
#endif
