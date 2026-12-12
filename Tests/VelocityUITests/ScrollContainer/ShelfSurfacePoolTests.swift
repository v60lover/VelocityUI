// ShelfSurfacePoolTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class ShelfSurfacePoolTests: XCTestCase {

    private func key(_ id: Int) -> BlockKey { BlockKey(itemID: id, index: 0) }
    private let viewport = CGSize(width: 320, height: 180)

    private func lease(_ pool: ShelfSurfacePool, _ id: Int, _ f: CGFloat, width: CGFloat = 2000) -> ShelfSurfacePool.Lease {
        let l = pool.acquire(for: key(id), visibleFraction: f)!
        l.surface.configure(viewport: viewport, contentWidth: width, restoredOffsetX: 0)
        return l
    }

    func testAcquireIsIdempotentForHeldKey() {
        let pool = ShelfSurfacePool(capacity: 2)
        let a = lease(pool, 1, 1)
        let b = pool.acquire(for: key(1), visibleFraction: 0.5)!
        XCTAssertTrue(a.surface === b.surface)
        XCTAssertEqual(pool.liveCount, 1)
    }

    func testLiveCountNeverExceedsCapacityAcrossChurn() {
        let pool = ShelfSurfacePool(capacity: 3)
        for i in 0..<40 {
            _ = pool.acquire(for: key(i), visibleFraction: CGFloat(i % 7) / 7 + 0.01 * CGFloat(i))
            if i % 3 == 0 { pool.release(key(i - 1)) }
            XCTAssertLessThanOrEqual(pool.liveCount, 3)
        }
    }

    func testEvictsLeastVisibleAndReportsItsOffset() {
        let pool = ShelfSurfacePool(capacity: 2)
        _ = lease(pool, 1, 0.9)
        let low = lease(pool, 2, 0.2)
        low.surface.setOffsetX(150)
        let third = pool.acquire(for: key(3), visibleFraction: 0.5)!
        XCTAssertEqual(third.evicted, .init(key: key(2), offsetX: 150))
        XCTAssertTrue(third.surface === low.surface)
        XCTAssertNil(pool.surface(for: key(2)))
        XCTAssertEqual(pool.heldKeys, [key(1), key(3)])
    }

    func testLessVisibleNewcomerIsDeniedAndNothingIsEvicted() {
        let pool = ShelfSurfacePool(capacity: 1)
        _ = lease(pool, 1, 0.6)
        XCTAssertNil(pool.acquire(for: key(2), visibleFraction: 0.6))
        XCTAssertNil(pool.acquire(for: key(2), visibleFraction: 0.1))
        XCTAssertEqual(pool.heldKeys, [key(1)])
    }

    func testTieOnFractionEvictsOlderLease() {
        let pool = ShelfSurfacePool(capacity: 2)
        _ = lease(pool, 1, 0.3)
        _ = lease(pool, 2, 0.3)
        let l = pool.acquire(for: key(3), visibleFraction: 0.9)!
        XCTAssertEqual(l.evicted?.key, key(1))
    }

    func testUpdatedFractionChangesWhoIsEvicted() {
        let pool = ShelfSurfacePool(capacity: 2)
        _ = lease(pool, 1, 0.9)
        _ = lease(pool, 2, 0.5)
        pool.updateVisibleFraction(0.1, for: key(1))
        XCTAssertEqual(pool.acquire(for: key(3), visibleFraction: 0.4)?.evicted?.key, key(1))
    }

    func testReleaseReturnsOffsetAndRecyclesLIFO() {
        let pool = ShelfSurfacePool(capacity: 2)
        let a = lease(pool, 1, 1)
        a.surface.setOffsetX(300)
        XCTAssertEqual(pool.release(key(1)), 300)
        XCTAssertNil(pool.release(key(1)))
        XCTAssertEqual(pool.idleCount, 1)
        let b = pool.acquire(for: key(2), visibleFraction: 1)!
        XCTAssertTrue(a.surface === b.surface)
        XCTAssertEqual(pool.liveCount, 1)
    }

    func testReturnedSurfaceIsCleanNoCrossShelfBleed() {
        let pool = ShelfSurfacePool(capacity: 1)
        let a = lease(pool, 1, 1)
        var reports: [CGFloat] = []
        a.surface.onScroll = { reports.append($0) }
        let layer = CALayer()
        a.surface.attach(contentLayer: layer)
        a.surface.setOffsetX(400)
        XCTAssertEqual(reports.last, 400)
        pool.release(key(1))
        XCTAssertEqual(a.surface.contentOffset, .zero)
        XCTAssertEqual(a.surface.contentSize, .zero)
        XCTAssertNil(a.surface.onScroll)
        XCTAssertNil(a.surface.contentLayer)
        XCTAssertNil(layer.superlayer)
        let count = reports.count
        let b = lease(pool, 2, 1)
        XCTAssertEqual(b.surface.contentOffset, .zero)
        XCTAssertEqual(reports.count, count, "old owner must not hear about the next shelf")
    }

    func testEvictionLeavesSurfaceCleanForNewOwner() {
        let pool = ShelfSurfacePool(capacity: 1)
        let a = lease(pool, 1, 0.1)
        a.surface.onScroll = { _ in XCTFail("stale callback") }
        a.surface.setOffsetX(0)
        a.surface.attach(contentLayer: CALayer())
        let b = pool.acquire(for: key(2), visibleFraction: 0.8)!
        XCTAssertNil(b.surface.contentLayer)
        XCTAssertEqual(b.surface.contentOffset, .zero)
        XCTAssertNil(b.surface.onScroll)
    }

    func testTrimDropsIdleAndReleasesHeldOutsideKeepSet() {
        let pool = ShelfSurfacePool(capacity: 4)
        _ = lease(pool, 1, 1)
        _ = lease(pool, 2, 1).surface.setOffsetX(40)
        _ = lease(pool, 3, 1)
        pool.release(key(3))
        XCTAssertEqual(pool.idleCount, 1)
        let released = pool.trim(keepingVisible: [key(1)])
        XCTAssertEqual(released, [.init(key: key(2), offsetX: 40)])
        XCTAssertEqual(pool.liveCount, 1)
        XCTAssertEqual(pool.idleCount, 0)
        XCTAssertEqual(pool.heldKeys, [key(1)])
        XCTAssertNotNil(pool.acquire(for: key(5), visibleFraction: 1), "pool still works after trim")
    }

    func testPoolDeinitWithEnvironmentReleasesAllSurfaces() {
        weak var weakHeld: ShelfScrollSurface?
        weak var weakIdle: ShelfScrollSurface?
        autoreleasepool {
            var env: RenderEnvironment? = RenderEnvironment(shelfSurfacePoolCapacity: 3)
            let pool = env!.shelfSurfacePool
            weakHeld = lease(pool, 1, 1).surface
            weakIdle = lease(pool, 2, 1).surface
            pool.release(key(2))
            XCTAssertNotNil(weakHeld)
            XCTAssertEqual(pool.capacity, 3)
            env = nil
        }
        XCTAssertNil(weakHeld)
        XCTAssertNil(weakIdle)
    }
}

@MainActor
final class ShelfScrollSurfaceTests: XCTestCase {
    private func configured(content: CGFloat = 1000) -> ShelfScrollSurface {
        let s = ShelfScrollSurface()
        s.configure(viewport: CGSize(width: 300, height: 100), contentWidth: content, restoredOffsetX: 0)
        return s
    }

    func testProgrammaticOffsetIsClamped() {
        let s = configured()
        s.setOffsetX(5000)
        XCTAssertEqual(s.contentOffset.x, 700)
        s.setOffsetX(-50)
        XCTAssertEqual(s.contentOffset.x, 0)
    }

    func testRestoredOffsetIsClampedToContent() {
        let s = ShelfScrollSurface()
        s.configure(viewport: CGSize(width: 300, height: 100), contentWidth: 400, restoredOffsetX: 900)
        XCTAssertEqual(s.contentOffset.x, 100)
    }

    func testContentShorterThanViewportCannotScroll() {
        let s = configured(content: 200)
        s.setOffsetX(50)
        XCTAssertEqual(s.contentOffset.x, 0)
    }

    func testShrinkingContentReclampsOffset() {
        let s = configured()
        s.setOffsetX(700)
        s.setContentWidth(500)
        XCTAssertEqual(s.contentOffset.x, 200)
    }

    func testOnScrollReportsOffsetChanges() {
        let s = configured()
        var seen: [CGFloat] = []
        s.onScroll = { seen.append($0) }
        s.setOffsetX(120)
        XCTAssertEqual(seen.last, 120)
    }

    func testAttachMovesContentLayerAndReplacesPrevious() {
        let s = configured()
        let a = CALayer(), b = CALayer()
        s.attach(contentLayer: a)
        XCTAssertTrue(a.superlayer === s.layer)
        s.attach(contentLayer: b)
        XCTAssertNil(a.superlayer)
        XCTAssertTrue(b.superlayer === s.layer)
    }

    // MARK: - Nested scrolling setup

    func testConfiguredHorizontalOnlyWithDirectionalLock() {
        let s = configured()
        XCTAssertTrue(s.isDirectionalLockEnabled)
        XCTAssertFalse(s.alwaysBounceVertical)
        XCTAssertFalse(s.showsHorizontalScrollIndicator)
        XCTAssertFalse(s.showsVerticalScrollIndicator)
        XCTAssertLessThanOrEqual(s.contentSize.height, s.bounds.height, "no vertical content")
        XCTAssertFalse(s.scrollsToTop)
    }

    func testPanBeginsOnlyForHorizontalDominantVelocity() {
        XCTAssertTrue(ShelfScrollSurface.shouldBeginPan(velocity: CGPoint(x: 300, y: 40)))
        XCTAssertFalse(ShelfScrollSurface.shouldBeginPan(velocity: CGPoint(x: 40, y: 300)))
        XCTAssertFalse(ShelfScrollSurface.shouldBeginPan(velocity: CGPoint(x: 100, y: 100)))
        XCTAssertFalse(ShelfScrollSurface.shouldBeginPan(velocity: .zero))
    }

    func testPanBeginsOnInterruptedDecelerationWithZeroVelocity() {
        XCTAssertTrue(ShelfScrollSurface.shouldBeginPan(velocity: .zero, isDecelerating: true))
        XCTAssertFalse(ShelfScrollSurface.shouldBeginPan(velocity: .zero, isDecelerating: false))
    }

    func testZeroVelocityFallsBackToTranslation() {
        XCTAssertTrue(ShelfScrollSurface.shouldBeginPan(velocity: .zero, translation: CGPoint(x: 12, y: 2)))
        XCTAssertFalse(ShelfScrollSurface.shouldBeginPan(velocity: .zero, translation: CGPoint(x: 2, y: 12),
                                                         isDecelerating: true))
    }

    func testVerticalDragStillFailsWhileDecelerating() {
        XCTAssertFalse(ShelfScrollSurface.shouldBeginPan(velocity: CGPoint(x: 10, y: 300), isDecelerating: true))
    }

    func testEdgePanMustWaitForShelfPanOnlyWhenScrolledAway() {
        XCTAssertTrue(ShelfScrollSurface.shelfPanBlocksEdgePan(otherIsScreenEdgePan: true, offsetX: 40))
        XCTAssertFalse(ShelfScrollSurface.shelfPanBlocksEdgePan(otherIsScreenEdgePan: true, offsetX: 0))
        XCTAssertFalse(ShelfScrollSurface.shelfPanBlocksEdgePan(otherIsScreenEdgePan: false, offsetX: 40))
    }

    func testSurfaceRequiresEdgePanToFailOnlyWhenScrolledAway() {
        let s = configured()
        let edge = UIScreenEdgePanGestureRecognizer()
        s.setOffsetX(100)
        XCTAssertTrue(s.gestureRecognizer(s.panGestureRecognizer, shouldBeRequiredToFailBy: edge))
        s.setOffsetX(0)
        XCTAssertFalse(s.gestureRecognizer(s.panGestureRecognizer, shouldBeRequiredToFailBy: edge))
    }

    func testSurfaceInsideOuterScrollViewKeepsOuterVerticallyScrollable() {
        let outer = UIScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        outer.contentSize = CGSize(width: 300, height: 3000)
        let s = configured()
        outer.addSubview(s)
        let window = UIWindow(frame: outer.frame)
        window.addSubview(outer)
        window.isHidden = false
        outer.setContentOffset(CGPoint(x: 0, y: 500), animated: false)
        XCTAssertEqual(outer.contentOffset.y, 500)
        XCTAssertEqual(s.contentOffset.y, 0, "inner surface never takes vertical offset")
        XCTAssertTrue(s.isDescendant(of: outer))
        window.isHidden = true
    }
}
#endif
