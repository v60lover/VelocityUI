// LongPressTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

private struct PressItem: Identifiable, Sendable, Equatable {
    let id: Int
}

private struct PressCell: RenderView {
    let item: PressItem
    var renderBody: AsyncImageNode { AsyncImageNode(url: nil, aspectRatio: 1.0) }
}

/// A long press reports what it landed on, so an untagged photo can be previewed and still keep
/// double-tap-to-like. Text keeps starting a selection.
@MainActor
final class LongPressTests: XCTestCase {
    private struct Post: Identifiable, Sendable {
        let id: Int
    }

    private struct Pressed: Equatable {
        let id: Int
        let target: LongPressTarget
        let frame: CGRect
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
            VStackNode(alignment: .leading, spacing: 8) {
                TextNode("Caption \(post.id)")
                AsyncImageNode(url: nil, aspectRatio: 1.5).padding(12)
                IconNode(systemName: "bookmark", size: 24).action("save")
            }
            .padding(20)
        }
        return feed
    }

    private struct Settled {
        let feed: FeedScrollView<Post>
        let cell: CGRect
        let text: CGRect
        let image: CGRect
        let icon: CGRect
    }

    /// Mounts three posts, waits for cell 1's measured frame, and returns fragment rects in content space.
    private func settledFeed() async throws -> Settled {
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
        func rect(_ match: (FragmentContent) -> Bool) throws -> CGRect {
            try XCTUnwrap(fragments.first { match($0.content) }).frame.offsetBy(dx: cell.minX, dy: cell.minY)
        }
        return Settled(
            feed: feed, cell: cell,
            text: try rect { if case .text = $0 { true } else { false } },
            image: try rect { if case .image = $0 { true } else { false } },
            icon: try rect { if case .icon = $0 { true } else { false } }
        )
    }

    private func press(_ s: Settled, at point: CGPoint) -> [Pressed] {
        var pressed: [Pressed] = []
        s.feed.onLongPress = { post, target, frame in pressed.append(Pressed(id: post.id, target: target, frame: frame)) }
        s.feed.beginLongPress(at: point)
        return pressed
    }

    private func center(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }

    func testLongPressOnUntaggedImageReportsMediaWithTheDrawnImageRect() async throws {
        let s = try await settledFeed()
        let pressed = press(s, at: center(s.image))
        XCTAssertEqual(pressed, [Pressed(id: 1, target: .media, frame: s.feed.convert(s.image, to: nil))],
                       "An untagged photo must report .media with its drawn rect, not its padded frame")
        await drainFeedWork(s.feed)
    }

    func testLongPressOnTaggedIconReportsItsAction() async throws {
        let s = try await settledFeed()
        let pressed = press(s, at: center(s.icon))
        XCTAssertEqual(pressed.map(\.id), [1])
        XCTAssertEqual(pressed.map(\.target), [.action(ActionID("save"))])
        XCTAssertEqual(pressed.first?.frame, s.feed.convert(s.icon, to: nil))
        await drainFeedWork(s.feed)
    }

    func testLongPressOnBlankSpaceReportsTheCell() async throws {
        let s = try await settledFeed()
        let pressed = press(s, at: CGPoint(x: s.cell.minX + 5, y: s.cell.midY))
        XCTAssertEqual(pressed, [Pressed(id: 1, target: .cell, frame: s.feed.convert(s.cell, to: nil))])
        await drainFeedWork(s.feed)
    }

    func testLongPressOnTextStartsASelectionInstead() async throws {
        let s = try await settledFeed()
        let pressed = press(s, at: CGPoint(x: s.text.minX + 2, y: s.text.midY))
        XCTAssertTrue(pressed.isEmpty, "Text must start a selection, not fire onLongPress")
        XCTAssertTrue(s.feed.textSelection.isActive)
        await drainFeedWork(s.feed)
    }

    func testAsyncFeedModifierRoutesToTheHandlerUntilDismantled() {
        var got: [LongPressTarget] = []
        let feed = AsyncFeed<PressItem, PressCell>(items: [PressItem(id: 1)], environment: RenderEnvironment()) {
            PressCell(item: $0)
        }.onLongPress { _, target, _ in got.append(target) }
        let coordinator = feed.makeCoordinator()
        let view = feed._testMakeUIView(coordinator: coordinator)

        view.onLongPress?(PressItem(id: 1), .media, .zero)
        XCTAssertEqual(got, [.media])

        AsyncFeed<PressItem, PressCell>.dismantleUIView(view, coordinator: coordinator)
        view.onLongPress?(PressItem(id: 1), .cell, .zero)
        XCTAssertEqual(got, [.media], "After dismantle the caller's handler must not be reached")
    }
}
#endif
