// TopInsetBounceTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

/// Under a navigation bar the feed rests at the top with a negative `contentOffset.y`. That resting
/// position is the top edge, not a rubber-band, so content height must be written, not deferred.
@MainActor
final class TopInsetBounceTests: XCTestCase {
    private struct Post: Identifiable, Sendable {
        let id: Int
    }

    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    /// A feed filling a large-title navigation controller's root view, settled at the top.
    private func feedUnderLargeTitle() async -> FeedScrollView<Post> {
        let frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let window = makeSceneWindow(frame: frame)
        let root = UIViewController()
        root.title = "Feed"
        let nav = UINavigationController(rootViewController: root)
        nav.navigationBar.prefersLargeTitles = true
        window.rootViewController = nav
        window.makeKeyAndVisible()
        self.window = window
        root.view.layoutIfNeeded()

        let feed = FeedScrollView<Post>(
            environment: RenderEnvironment(),
            frame: root.view.bounds,
            warmWindow: .items(ahead: 10, behind: 10),
            estimatedItemHeight: 300
        )
        feed.itemEquals = { $0.id == $1.id }
        feed.cellBuilder = { post in TextNode("Post \(post.id)") }
        root.view.addSubview(feed)
        let insetDeadline = ContinuousClock.now.advanced(by: .seconds(5))
        while feed.adjustedContentInset.top == 0, ContinuousClock.now < insetDeadline {
            window.layoutIfNeeded()
            await Task.yield()
        }
        feed.items = (0..<30).map { Post(id: $0) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline, !(feed.estimatedIndices.isEmpty && feed._pendingFragmentIndicesCount == 0) {
            feed.layoutSubviews()
            await feed.pipeline.waitForCurrentPrefetch()
            await Task.yield()
        }
        feed.layoutSubviews()
        return feed
    }

    func testRestingAtTheTopUnderANavBarWritesTheRealHeight() async throws {
        let feed = await feedUnderLargeTitle()
        XCTAssertGreaterThan(feed.adjustedContentInset.top, 0, "Precondition: the nav bar insets the feed")
        XCTAssertEqual(feed.contentOffset.y, -feed.adjustedContentInset.top, "Precondition: resting at the top edge")

        XCTAssertGreaterThan(feed.contentSize.height, 0, "Content height must never go negative")
        XCTAssertEqual(feed.contentSize.height, feed.naturalContentHeight(), accuracy: 0.5,
                       "At rest at the top the authoritative height must be written")
        XCTAssertEqual(feed._debugDeferredContentSizeDelta, 0, "Nothing may be withheld while at rest")

        let before = feed.contentSize.height
        feed.applyContentHeightDelta(10)
        XCTAssertEqual(feed.contentSize.height, before + 10, "At the top edge a height change is written at once")
        XCTAssertEqual(feed._debugDeferredContentSizeDelta, 0)
        await drainFeedWork(feed)
    }

    func testOverPullPastTheInsetTopStillDefers() async throws {
        let feed = await feedUnderLargeTitle()
        feed.contentOffset.y = -feed.adjustedContentInset.top - 40
        let before = feed.contentSize.height

        feed.applyContentHeightDelta(10)

        XCTAssertEqual(feed.contentSize.height, before, "A real top over-pull must not move the bounce target")
        XCTAssertEqual(feed._debugDeferredContentSizeDelta, 10, "The delta is withheld until the bounce settles")
        await drainFeedWork(feed)
    }
}
#endif
