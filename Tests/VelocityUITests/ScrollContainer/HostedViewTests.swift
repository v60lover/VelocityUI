// HostedViewTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

private final class BuildCounter: @unchecked Sendable {
    var builds = 0
    var updates = 0
}

private struct MapContent: HostedViewContent {
    let post: Int
    var city = "Paris"
    let counter: BuildCounter
    static func == (a: Self, b: Self) -> Bool { a.post == b.post && a.city == b.city }
    func hash(into h: inout Hasher) { h.combine(post); h.combine(city) }
    @MainActor func makeView() -> UIView {
        counter.builds += 1
        let v = UIView()
        v.accessibilityIdentifier = "\(post)-\(city)"
        return v
    }
    @MainActor func update(_ view: UIView) -> Bool {
        counter.updates += 1
        view.accessibilityIdentifier = "\(post)-\(city)"
        return true
    }
}

private struct RebuildContent: HostedViewContent {
    let tag: Int
    @MainActor func makeView() -> UIView { let v = UIView(); v.tag = tag; return v }
}

private struct PooledMap: HostedViewContent {
    let post: Int
    let counter: BuildCounter
    var reuseID: String? { "map" }
    static func == (a: Self, b: Self) -> Bool { a.post == b.post }
    func hash(into h: inout Hasher) { h.combine(post) }
    @MainActor func makeView() -> UIView {
        counter.builds += 1
        let v = UIView()
        v.accessibilityIdentifier = "\(post)"
        return v
    }
    @MainActor func reset(_ view: UIView) { view.accessibilityValue = "reset"; view.accessibilityIdentifier = nil }
    @MainActor func update(_ view: UIView) -> Bool { view.accessibilityIdentifier = "\(post)"; return true }
}

@MainActor
private final class Owner: HostedViewOwner {
    var nudges = 0
    func hostedViewsDidChange() { nudges += 1 }
}

/// Re-requests its own slot the moment it is told views changed, as a shelf does.
@MainActor
private final class ResyncingOwner: HostedViewOwner {
    var resync: () -> Void = {}
    var nudgesInsideRequest = 0
    static var insideRequest = false
    func hostedViewsDidChange() {
        if Self.insideRequest { nudgesInsideRequest += 1 }
        resync()
    }
}

@MainActor
final class HostedViewStoreTests: XCTestCase {
    private func store(capacity: Int = 3, parking: Int = 8, center: NotificationCenter = NotificationCenter()) -> HostedViewStore {
        HostedViewStore(capacity: capacity, parkingCapacity: parking, notificationCenter: center, usesDisplayLink: false)
    }
    private func key(_ i: Int) -> BlockKey { BlockKey(itemID: i, index: 0) }
    private func box(_ c: some HostedViewContent) -> HostedContentBox {
        HostingNode(c, height: 10).descriptor.content!
    }
    private func ask(_ s: HostedViewStore, _ i: Int, _ c: some HostedViewContent, fraction: CGFloat = 1, owner: Owner) -> UIView? {
        s.request(key(i), content: box(c), appearanceHash: c.hashValue, fraction: fraction, owner: owner)
    }

    func testBuildsOnCommitOneViewPerFrameMostVisibleFirst() {
        let s = store(), owner = Owner(), counter = BuildCounter()
        XCTAssertNil(ask(s, 1, MapContent(post: 1, counter: counter), fraction: 0.2, owner: owner))
        XCTAssertNil(ask(s, 2, MapContent(post: 2, counter: counter), fraction: 0.9, owner: owner))
        s.commit()
        XCTAssertEqual(counter.builds, 1, "one build per frame")
        XCTAssertEqual(owner.nudges, 1)
        XCTAssertNotNil(ask(s, 2, MapContent(post: 2, counter: counter), fraction: 0.9, owner: owner), "most visible first")
        XCTAssertNil(ask(s, 1, MapContent(post: 1, counter: counter), fraction: 0.2, owner: owner))
        s.commit()
        XCTAssertEqual(counter.builds, 2)
        XCTAssertNotNil(ask(s, 1, MapContent(post: 1, counter: counter), fraction: 0.2, owner: owner))
    }

    func testEqualVisibilityBuildsTheEarliestRequestFirst() {
        let s = store(), owner = Owner(), counter = BuildCounter()
        for i in 0..<5 { _ = ask(s, i, MapContent(post: i, counter: counter), fraction: 1, owner: owner) }
        for _ in 0..<3 { s.commit() }
        for i in 0..<3 {
            XCTAssertNotNil(ask(s, i, MapContent(post: i, counter: counter), fraction: 1, owner: owner), "top view \(i) built")
        }
    }

    func testCapacityParksTheLeastVisibleView() {
        let s = store(capacity: 2), owner = Owner(), counter = BuildCounter()
        let fractions: [CGFloat] = [0.9, 0.5, 0.2]
        for _ in 0..<5 {
            for (i, f) in fractions.enumerated() { _ = ask(s, i, MapContent(post: i, counter: counter), fraction: f, owner: owner) }
            s.commit()
        }
        for (i, f) in fractions.enumerated() { _ = ask(s, i, MapContent(post: i, counter: counter), fraction: f, owner: owner) }
        XCTAssertLessThanOrEqual(s.attachedCount, 2)
        XCTAssertNil(ask(s, 2, MapContent(post: 2, counter: counter), fraction: 0.2, owner: owner), "least visible waits")
        XCTAssertNotNil(ask(s, 0, MapContent(post: 0, counter: counter), fraction: 0.9, owner: owner))
        XCTAssertEqual(counter.builds, 2, "no build for a slot without room")
    }

    func testParkingAVictimNeverCallsBackIntoAnOwnerDuringARequest() {
        let s = store(capacity: 1), counter = BuildCounter()
        let shelf = ResyncingOwner(), feed = Owner()
        let low = MapContent(post: 0, counter: counter), high = MapContent(post: 1, counter: counter)
        func askLow() -> UIView? { s.request(key(0), content: box(low), appearanceHash: low.hashValue, fraction: 0.5, owner: shelf) }
        func askHigh() -> UIView? {
            ResyncingOwner.insideRequest = true
            defer { ResyncingOwner.insideRequest = false }
            return ask(s, 1, high, fraction: 0.9, owner: feed)
        }
        _ = askLow(); s.commit()
        XCTAssertNotNil(askLow())
        shelf.resync = { _ = askLow() }
        _ = askHigh(); s.commit()
        XCTAssertNotNil(askHigh(), "the more visible view takes the only slot")
        XCTAssertEqual(shelf.nudgesInsideRequest, 0, "owners are told after the request, not inside it")
        XCTAssertLessThanOrEqual(s.attachedCount, 1)
        s.commit()
        XCTAssertNil(askLow(), "the parked view waits for room")
        XCTAssertLessThanOrEqual(s.attachedCount, 1)
    }

    func testReleaseParksAndReturningGetsTheSameViewBack() {
        let s = store(), owner = Owner(), counter = BuildCounter()
        let content = MapContent(post: 1, counter: counter)
        _ = ask(s, 1, content, owner: owner)
        s.commit()
        let view = ask(s, 1, content, owner: owner)
        let parent = UIView()
        parent.addSubview(view!)
        s.release(key(1))
        XCTAssertNil(view?.superview, "released view is detached")
        XCTAssertEqual(s.parkedCount, 1)
        XCTAssertTrue(ask(s, 1, content, owner: owner) === view, "same view, same state")
        XCTAssertEqual(counter.builds, 1)
    }

    func testParkingIsBoundedAndDropsTheOldest() {
        let s = store(parking: 1), owner = Owner(), counter = BuildCounter()
        for i in 0..<2 {
            _ = ask(s, i, MapContent(post: i, counter: counter), owner: owner)
            s.commit()
            _ = ask(s, i, MapContent(post: i, counter: counter), owner: owner)
        }
        s.release(key(0))
        s.release(key(1))
        XCTAssertEqual(s.parkedCount, 1)
        XCTAssertNil(ask(s, 0, MapContent(post: 0, counter: counter), owner: owner), "oldest parked view was dropped")
        XCTAssertNotNil(ask(s, 1, MapContent(post: 1, counter: counter), owner: owner))
    }

    func testContentChangeUpdatesInPlaceOrRebuilds() {
        let s = store(), owner = Owner(), counter = BuildCounter()
        _ = ask(s, 1, MapContent(post: 1, counter: counter), owner: owner)
        s.commit()
        let view = ask(s, 1, MapContent(post: 1, counter: counter), owner: owner)
        let tokyo = ask(s, 1, MapContent(post: 1, city: "Tokyo", counter: counter), owner: owner)
        XCTAssertTrue(tokyo === view)
        XCTAssertEqual(view?.accessibilityIdentifier, "1-Tokyo")
        XCTAssertEqual(counter.updates, 1)

        _ = ask(s, 2, RebuildContent(tag: 1), owner: owner)
        s.commit()
        let first = ask(s, 2, RebuildContent(tag: 1), owner: owner)
        XCTAssertNil(ask(s, 2, RebuildContent(tag: 2), owner: owner), "no update(_:) means rebuild")
        s.commit()
        let second = ask(s, 2, RebuildContent(tag: 2), owner: owner)
        XCTAssertFalse(second === first)
        XCTAssertEqual(second?.tag, 2)
    }

    func testMemoryWarningDropsParkedViewsOnly() {
        let center = NotificationCenter()
        let s = store(center: center), owner = Owner(), counter = BuildCounter()
        for i in 0..<2 {
            _ = ask(s, i, MapContent(post: i, counter: counter), owner: owner)
            s.commit()
            _ = ask(s, i, MapContent(post: i, counter: counter), owner: owner)
        }
        s.release(key(0))
        center.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertEqual(s.parkedCount, 0)
        XCTAssertEqual(s.attachedCount, 1)
    }

    func testReuseIDHandsADroppedViewToAnotherPostAfterReset() {
        let s = store(parking: 1), owner = Owner(), counter = BuildCounter()
        var views: [UIView] = []
        for i in 0..<2 {
            _ = ask(s, i, PooledMap(post: i, counter: counter), owner: owner)
            s.commit()
            views.append(ask(s, i, PooledMap(post: i, counter: counter), owner: owner)!)
        }
        s.release(key(0))
        s.release(key(1))
        XCTAssertEqual(s.pooledCount, 1, "the oldest parked view went to the reuse pool")
        _ = ask(s, 5, PooledMap(post: 5, counter: counter), owner: owner)
        s.commit()
        let reused = ask(s, 5, PooledMap(post: 5, counter: counter), owner: owner)
        XCTAssertTrue(reused === views[0])
        XCTAssertEqual(reused?.accessibilityValue, "reset")
        XCTAssertEqual(reused?.accessibilityIdentifier, "5", "update applied after reset")
        XCTAssertEqual(counter.builds, 2, "no new build")
        XCTAssertEqual(s.pooledCount, 0)
    }

    func testViewsNeverCrossKeys() {
        let s = store(), owner = Owner(), counter = BuildCounter()
        _ = ask(s, 1, MapContent(post: 1, counter: counter), owner: owner)
        s.commit()
        let one = ask(s, 1, MapContent(post: 1, counter: counter), owner: owner)
        s.release(key(1))
        XCTAssertNil(ask(s, 2, MapContent(post: 2, counter: counter), owner: owner), "a parked view is never handed to another key")
        s.commit()
        XCTAssertFalse(ask(s, 2, MapContent(post: 2, counter: counter), owner: owner) === one)
    }
}

@MainActor
final class FeedHostedViewTests: XCTestCase {
    private struct Row: Identifiable, Sendable { let id: Int }

    private func makeEnvironment(capacity: Int = 3) -> (RenderEnvironment, HostedViewStore) {
        let dc = DimensionCache()
        let videoPrep = VideoPreparationActor()
        let store = HostedViewStore(capacity: capacity, parkingCapacity: 8, notificationCenter: NotificationCenter(), usesDisplayLink: false)
        let env = RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(dimensionCache: dc), gifActor: GIFActor(),
            videoController: VideoController(videoPreparation: videoPrep),
            videoPreparation: videoPrep, bitmapCache: BitmapCache(), hostedViews: store)
        return (env, store)
    }

    private func makeFeed(_ env: RenderEnvironment, counter: BuildCounter, rows: Int = 30) -> FeedScrollView<Row> {
        let feed = FeedScrollView<Row>(environment: env, frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        feed.cellBuilder = { row in
            VStackNode(spacing: 0) {
                TextNode("Post \(row.id)")
                HostingNode(MapContent(post: row.id, counter: counter), height: 200)
            }
        }
        feed.items = (0..<rows).map { Row(id: $0) }
        return feed
    }

    private func settle(_ feed: FeedScrollView<Row>, _ store: HostedViewStore, _ message: String, until condition: () -> Bool) async {
        var spins = 0
        while !condition() && spins < 100_000 {
            feed.layoutSubviews()
            store.commit()
            await Task.yield()
            spins += 1
        }
        XCTAssertTrue(condition(), message)
    }

    func testViewsMountAboveTheOverlayAtTheirSlotAndTrackScroll() async throws {
        let (env, store) = makeEnvironment()
        let counter = BuildCounter()
        let feed = makeFeed(env, counter: counter)
        await settle(feed, store, "the first map mounts") { feed.hostedViews.placedViews[BlockKey(itemID: 0, index: 1)] != nil }
        let map = try XCTUnwrap(feed.hostedViews.placedViews[BlockKey(itemID: 0, index: 1)])
        XCTAssertTrue(map.superview === feed)
        let overlay = try XCTUnwrap(feed.subviews.firstIndex(of: feed.interactionOverlay))
        XCTAssertGreaterThan(try XCTUnwrap(feed.subviews.firstIndex(of: map)), overlay, "above the tap overlay")
        XCTAssertEqual(map.frame.width, 375)
        XCTAssertEqual(map.frame.height, 200)
        XCTAssertEqual(map.frame.minY, feed.resolvedFrames[0].maxY - 200, accuracy: 0.5)
        XCTAssertEqual(map.accessibilityIdentifier, "0-Paris")
    }

    func testFlickKeepsViewsBoundedAndBuildsOnePerFrame() async {
        let (env, store) = makeEnvironment(capacity: 3)
        let counter = BuildCounter()
        let feed = makeFeed(env, counter: counter, rows: 60)
        await settle(feed, store, "a map mounts") { !feed.hostedViews.placedViews.isEmpty }
        var y: CGFloat = 0
        while y < 6000 {
            y += 900
            let before = counter.builds
            feed.contentOffset = CGPoint(x: 0, y: y)
            feed.layoutSubviews()
            store.commit()
            XCTAssertLessThanOrEqual(counter.builds - before, 1, "at most one build per frame")
            XCTAssertLessThanOrEqual(store.attachedCount, 3)
            XCTAssertLessThanOrEqual(store.parkedCount, 8)
            XCTAssertEqual(feed.subviews.filter { v in feed.hostedViews.placedViews.values.contains { $0 === v } }.count,
                           feed.hostedViews.placedViews.count, "no orphan hosted views")
        }
    }

    func testScrollingBackReattachesTheSameView() async throws {
        let (env, store) = makeEnvironment()
        let counter = BuildCounter()
        let feed = makeFeed(env, counter: counter)
        let k = BlockKey(itemID: 0, index: 1)
        await settle(feed, store, "map mounts") { feed.hostedViews.placedViews[k] != nil }
        let map = try XCTUnwrap(feed.hostedViews.placedViews[k])
        feed.contentOffset = CGPoint(x: 0, y: 1500)
        feed.layoutSubviews()
        XCTAssertNil(map.superview, "off screen: parked")
        feed.contentOffset = .zero
        feed.layoutSubviews()
        XCTAssertTrue(feed.hostedViews.placedViews[k] === map, "back on screen: the same view")
    }

    func testSlotShowsAPlaceholderUntilItsViewIsBuilt() async throws {
        let (env, store) = makeEnvironment()
        let counter = BuildCounter()
        let feed = makeFeed(env, counter: counter)
        let k = BlockKey(itemID: 0, index: 1)
        var spins = 0
        while feed.hostedViews.placeholderFrames[k] == nil && spins < 100_000 {
            feed.layoutSubviews(); await Task.yield(); spins += 1
        }
        let placeholder = try XCTUnwrap(feed.hostedViews.placeholderFrames[k])
        await settle(feed, store, "map mounts") { feed.hostedViews.placedViews[k] != nil }
        XCTAssertEqual(feed.hostedViews.placedViews[k]?.frame, placeholder, "no jump on swap")
        XCTAssertNil(feed.hostedViews.placeholderFrames[k])
    }

    func testContentChangeReachesTheLiveView() async throws {
        let (env, store) = makeEnvironment()
        let counter = BuildCounter()
        let feed = makeFeed(env, counter: counter, rows: 3)
        let k = BlockKey(itemID: 0, index: 1)
        await settle(feed, store, "map mounts") { feed.hostedViews.placedViews[k] != nil }
        let map = try XCTUnwrap(feed.hostedViews.placedViews[k])
        feed.cellBuilder = { row in
            VStackNode(spacing: 0) {
                TextNode("Post \(row.id)")
                HostingNode(MapContent(post: row.id, city: "Tokyo", counter: counter), height: 200)
            }
        }
        feed.items = (0..<3).map { Row(id: $0) }
        await settle(feed, store, "update applied") { map.accessibilityIdentifier == "0-Tokyo" }
        XCTAssertTrue(feed.hostedViews.placedViews[k] === map, "updated in place")
    }
}
#endif
