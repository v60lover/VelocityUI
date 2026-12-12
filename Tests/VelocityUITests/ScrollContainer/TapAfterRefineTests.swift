// TapAfterRefineTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

/// Cells mount at an estimated height and move once the pipeline measures the real one.
/// Tap resolution must follow the cells to where they are drawn.
@MainActor
final class TapAfterRefineTests: XCTestCase {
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
            HStackNode {
                TextNode("Post \(post.id)")
                IconNode(systemName: "bookmark", size: 24).action("save")
            }
        }
        return feed
    }

    func testTapOnALowerCellHitsItsActionAfterTheCellAboveIsRefined() async throws {
        let feed = makeFeed()
        var taps: [(Int, ActionID)] = []
        var cellTaps = 0
        feed.onNodeTap = { post, action, _ in taps.append((post.id, action)) }
        feed.onTap = { _, _ in cellTaps += 1 }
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
        let first = try XCTUnwrap(feed._debugResolvedFrame(at: 0))
        XCTAssertNotEqual(first.height, 300, "Precondition: the real height must differ from the estimate")

        let cellFrame = try XCTUnwrap(feed._debugResolvedFrame(at: 1))
        let icon = try XCTUnwrap(feed._debugFragments(at: 1).first {
            if case .icon = $0.content { true } else { false }
        })
        XCTAssertEqual(feed.frameMap[1], cellFrame, "Tap geometry must follow the refined cell frame")

        feed.handleTap(at: CGPoint(x: cellFrame.minX + icon.frame.midX, y: cellFrame.minY + icon.frame.midY))

        XCTAssertEqual(taps.map(\.0), [1], "The tap must resolve to the cell drawn under it")
        XCTAssertEqual(taps.map(\.1), [ActionID("save")], "The tap must reach the icon's action")
        XCTAssertEqual(cellTaps, 0, "The tap must not fall through to the whole cell")
        await drainFeedWork(feed)
    }
}
#endif
