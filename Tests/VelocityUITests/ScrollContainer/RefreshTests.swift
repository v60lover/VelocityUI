// RefreshTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

private struct RefreshItem: Identifiable, Sendable, Equatable {
    let id: Int
}

private struct RefreshCell: RenderView {
    let item: RefreshItem
    var renderBody: AsyncImageNode { AsyncImageNode(url: nil, aspectRatio: 1.0) }
}

/// Holds a refresh handler open until the test releases it, so "still running" is a state the
/// test controls instead of a timing window.
@MainActor
private final class Gate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var isOpen = false

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        isOpen = true
        continuation?.resume()
        continuation = nil
    }
}

/// Pull-to-refresh: a control exists only while a handler is set, one pull runs the handler once,
/// and the spinner hides when it returns.
@MainActor
final class RefreshTests: XCTestCase {
    private struct Post: Identifiable, Sendable {
        let id: Int
    }

    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    private func makeFeed() -> FeedScrollView<Post> {
        let frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        let feed = FeedScrollView<Post>(
            environment: RenderEnvironment(),
            frame: frame,
            warmWindow: .items(ahead: 10, behind: 10),
            estimatedItemHeight: 300
        )
        feed.itemEquals = { $0.id == $1.id }
        feed.cellBuilder = { post in TextNode("Post \(post.id)") }
        let window = makeSceneWindow(frame: frame)
        window.addSubview(feed)
        self.window = window
        return feed
    }

    private func waitUntil(_ condition: @MainActor () -> Bool, _ message: String) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition(), ContinuousClock.now < deadline { await Task.yield() }
        XCTAssertTrue(condition(), message)
    }

    private func pull(_ control: UIRefreshControl) {
        control.beginRefreshing()
        control.sendActions(for: .valueChanged)
    }

    func testControlExistsOnlyWhileAHandlerIsSet() throws {
        let feed = makeFeed()
        XCTAssertNil(feed.refreshControl, "No handler, no refresh control")
        XCTAssertFalse(feed.alwaysBounceVertical)

        feed.onRefresh = {}
        let control = try XCTUnwrap(feed.refreshControl)
        XCTAssertTrue(feed.alwaysBounceVertical, "A short feed must still be pullable")

        feed.onRefresh = {}
        XCTAssertTrue(feed.refreshControl === control, "Replacing the handler must not reinstall")

        feed.onRefresh = nil
        XCTAssertNil(feed.refreshControl)
        XCTAssertFalse(feed.alwaysBounceVertical, "Removing the control restores the bounce setting")
    }

    func testOnePullRunsTheHandlerOnceAndEndsTheSpinner() async throws {
        let feed = makeFeed()
        let gate = Gate()
        var runs = 0
        feed.onRefresh = {
            runs += 1
            await gate.wait()
        }
        let control = try XCTUnwrap(feed.refreshControl)

        pull(control)
        await waitUntil({ runs == 1 }, "The pull must start the handler")
        XCTAssertTrue(control.isRefreshing, "The spinner shows while the handler runs")
        let running = try XCTUnwrap(feed.refreshDriver.task)

        control.sendActions(for: .valueChanged)
        XCTAssertEqual(feed.refreshDriver.task, running, "A second pull while running must not start another refresh")

        gate.open()
        await waitUntil({ !feed.refreshDriver.isRunning }, "The refresh must finish once the handler returns")
        XCTAssertFalse(control.isRefreshing, "The spinner must hide when the handler returns")
        XCTAssertEqual(runs, 1, "One pull runs the handler exactly once")

        pull(control)
        await waitUntil({ runs == 2 }, "A later pull starts a new refresh")
        await waitUntil({ !feed.refreshDriver.isRunning }, "The second refresh finishes too")
    }

    func testItemsPrependedDuringRefreshAppearAtTheTopWithoutAJump() async throws {
        let feed = makeFeed()
        feed.items = (0..<3).map { Post(id: $0) }
        feed.layoutSubviews()
        await drainFeedWork(feed)
        feed.layoutSubviews()
        let offsetBefore = feed.contentOffset.y

        feed.onRefresh = { [weak feed] in
            guard let feed else { return }
            feed.items = [Post(id: -1)] + feed.items
        }
        pull(try XCTUnwrap(feed.refreshControl))
        await waitUntil({ !feed.refreshDriver.isRunning && feed.items.count == 4 }, "The refresh must prepend")

        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline, feed.visibleCells[0] == nil || feed.frameMap[0] == nil {
            await feed.pipeline.waitForCurrentPrefetch()
            await Task.yield()
            feed.layoutSubviews()
        }
        XCTAssertEqual(feed.items.first?.id, -1)
        XCTAssertNotNil(feed.visibleCells[0], "The new first item must be on screen")
        XCTAssertEqual(feed.frameMap[0]?.minY, 0, "The new item sits at the very top")
        XCTAssertEqual(feed.contentOffset.y, offsetBefore, "Prepending at the top must not move the scroll")
        await drainFeedWork(feed)
    }

    func testClearingTheHandlerMidRefreshCancelsItAndRemovesTheControl() async throws {
        let feed = makeFeed()
        let gate = Gate()
        var started = false
        var wasCancelled = false
        feed.onRefresh = {
            started = true
            await gate.wait()
            wasCancelled = Task.isCancelled
        }
        let control = try XCTUnwrap(feed.refreshControl)
        pull(control)
        await waitUntil({ started }, "The pull must start the handler")

        feed.onRefresh = nil
        XCTAssertNil(feed.refreshControl, "Clearing the handler removes the control")
        XCTAssertFalse(feed.refreshDriver.isRunning)
        XCTAssertFalse(control.isRefreshing, "The removed control must not keep spinning")

        gate.open()
        await waitUntil({ wasCancelled }, "The running refresh must be cancelled")
    }

    func testAsyncFeedModifierInstallsAndRemovesTheControl() async throws {
        let env = RenderEnvironment()
        let items = [RefreshItem(id: 1)]
        let plain = AsyncFeed<RefreshItem, RefreshCell>(items: items, environment: env) { RefreshCell(item: $0) }
        var refreshes = 0
        let withRefresh = plain.onRefresh { refreshes += 1 }

        let coordinator = withRefresh.makeCoordinator()
        let view = withRefresh._testMakeUIView(coordinator: coordinator)
        XCTAssertNotNil(view.refreshControl, "The modifier must install the control at mount")
        await view.onRefresh?()
        XCTAssertEqual(refreshes, 1, "The view must route to the caller's handler")

        plain._testUpdateUIView(uiView: view, coordinator: coordinator)
        XCTAssertNil(view.refreshControl, "Dropping the modifier must remove the control")

        withRefresh._testUpdateUIView(uiView: view, coordinator: coordinator)
        XCTAssertNotNil(view.refreshControl, "Adding it back must reinstall the control")

        AsyncFeed<RefreshItem, RefreshCell>.dismantleUIView(view, coordinator: coordinator)
        XCTAssertNil(view.refreshControl, "Dismantling the feed removes the control")
    }
}
#endif
