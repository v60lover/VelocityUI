// HostedControllerTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
import SwiftUI
@_spi(Diagnostics) @testable import VelocityUI

private struct PollCard: View, Hashable, Sendable {
    let votes: Int
    var body: some View { Text("Votes: \(votes)") }
}

@MainActor
final class HostedControllerTests: XCTestCase {
    private struct Row: Identifiable, Sendable { let id: Int }

    private func makeFeed(votes: Int = 1, rows: Int = 20) -> (UIViewController, FeedScrollView<Row>, HostedViewStore) {
        let dc = DimensionCache()
        let videoPrep = VideoPreparationActor()
        let store = HostedViewStore(capacity: 3, parkingCapacity: 8, notificationCenter: NotificationCenter(), usesDisplayLink: false)
        let env = RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(dimensionCache: dc), gifActor: GIFActor(),
            videoController: VideoController(videoPreparation: videoPrep),
            videoPreparation: videoPrep, bitmapCache: BitmapCache(), hostedViews: store)
        let parent = UIViewController()
        parent.view.frame = CGRect(x: 0, y: 0, width: 375, height: 667)
        let feed = FeedScrollView<Row>(environment: env, frame: parent.view.bounds)
        parent.view.addSubview(feed)
        feed.cellBuilder = { row in
            VStackNode(spacing: 0) {
                TextNode("Post \(row.id)")
                HostingNode(swiftUI: PollCard(votes: votes + row.id), height: 120)
            }
        }
        feed.items = (0..<rows).map { Row(id: $0) }
        return (parent, feed, store)
    }

    private func settle(_ feed: FeedScrollView<Row>, _ store: HostedViewStore, until condition: () -> Bool) async {
        var spins = 0
        while !condition() && spins < 100_000 {
            feed.layoutSubviews()
            store.commit()
            await Task.yield()
            spins += 1
        }
        XCTAssertTrue(condition())
    }

    private let key = BlockKey(itemID: 0, index: 1)

    func testSwiftUIContentIsAChildControllerWhileOnScreen() async throws {
        let (parent, feed, store) = makeFeed()
        await settle(feed, store) { feed.hostedViews.placedViews[key] != nil }
        let host = try XCTUnwrap(feed.hostedViews.placedViews[key] as? HostedControllerView)
        XCTAssertTrue(host.controller.parent === parent)
        XCTAssertTrue(host.controller is UIHostingController<PollCard>)
        XCTAssertEqual(host.frame.size, CGSize(width: 375, height: 120), "declared slot, not the SwiftUI size")

        feed.contentOffset = CGPoint(x: 0, y: 1500)
        feed.layoutSubviews()
        XCTAssertNil(host.controller.parent, "parked: removed from the parent")
        feed.contentOffset = .zero
        feed.layoutSubviews()
        XCTAssertTrue(host.controller.parent === parent, "re-attached: child again")
    }

    func testNewSwiftUIValueReplacesRootViewWithoutRebuild() async throws {
        let (_, feed, store) = makeFeed(rows: 3)
        await settle(feed, store) { feed.hostedViews.placedViews[key] != nil }
        let host = try XCTUnwrap(feed.hostedViews.placedViews[key] as? HostedControllerView)
        let hosting = try XCTUnwrap(host.controller as? UIHostingController<PollCard>)
        feed.cellBuilder = { row in
            VStackNode(spacing: 0) {
                TextNode("Post \(row.id)")
                HostingNode(swiftUI: PollCard(votes: 50 + row.id), height: 120)
            }
        }
        feed.items = (0..<3).map { Row(id: $0) }
        await settle(feed, store) { hosting.rootView.votes == 50 }
        XCTAssertTrue(feed.hostedViews.placedViews[key] === host)
    }

    func testWithoutAParentControllerTheViewStillShows() async throws {
        let (_, feed, store) = makeFeed()
        feed.removeFromSuperview()
        await settle(feed, store) { feed.hostedViews.placedViews[key] != nil }
        let host = try XCTUnwrap(feed.hostedViews.placedViews[key] as? HostedControllerView)
        XCTAssertNil(host.controller.parent)
        XCTAssertTrue(host.controller.view.superview === host)
    }
}
#endif
