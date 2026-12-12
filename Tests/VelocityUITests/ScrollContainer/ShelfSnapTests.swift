// ShelfSnapTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

final class ShelfSnapTargetTests: XCTestCase {
    // Pitch 148 (140 + 8); viewport 300 fits 2 cards, so a page is 296.
    private func target(
        _ mode: ShelfSnap, proposed: CGFloat, current: CGFloat, v: CGFloat = 0, maxOffset: CGFloat = 700
    ) -> CGFloat {
        ShelfSnapTarget.target(
            proposed: proposed, current: current, velocityX: v, mode: mode,
            cardWidth: 140, spacing: 8, viewportWidth: 300, maxOffset: maxOffset)
    }

    func testContinuousIsUnmodified() {
        XCTAssertEqual(target(.continuous, proposed: 233.5, current: 100, v: 2), 233.5)
    }

    func testSlowReleaseSnapsToNearestCard() {
        XCTAssertEqual(target(.leadingBoundary, proposed: 200, current: 190), 148)
        XCTAssertEqual(target(.leadingBoundary, proposed: 230, current: 190), 296)
    }

    func testFlickAdvancesAtLeastOneCardEvenWhenProjectionIsShort() {
        XCTAssertEqual(target(.leadingBoundary, proposed: 160, current: 150, v: 1), 296)
        XCTAssertEqual(target(.leadingBoundary, proposed: 440, current: 444, v: -1), 296)
    }

    func testFlickKeepsFartherProjection() {
        XCTAssertEqual(target(.leadingBoundary, proposed: 600, current: 150, v: 3), 592)
    }

    func testClampsAtBothEnds() {
        XCTAssertEqual(target(.leadingBoundary, proposed: -100, current: 50, v: -1), 0)
        XCTAssertEqual(target(.leadingBoundary, proposed: 5000, current: 50, v: 3), 700)
    }

    func testLastCardStopMayBeUnaligned() {
        XCTAssertEqual(target(.leadingBoundary, proposed: 700, current: 650, v: 1), 700)
    }

    func testPagingStepIsWholeCardsThatFit() {
        XCTAssertEqual(
            ShelfSnapTarget.stride(mode: .paging, cardWidth: 140, spacing: 8, viewportWidth: 300), 296)
        XCTAssertEqual(
            ShelfSnapTarget.stride(mode: .paging, cardWidth: 400, spacing: 8, viewportWidth: 300), 408)
        XCTAssertEqual(target(.paging, proposed: 100, current: 0, v: 1), 296)
        XCTAssertEqual(target(.paging, proposed: 400, current: 100), 296)
    }

    func testPagingHardFlickMovesExactlyOnePage() {
        XCTAssertEqual(target(.paging, proposed: 2000, current: 0, v: 5, maxOffset: 5000), 296)
        XCTAssertEqual(target(.paging, proposed: 2000, current: 150, v: 5, maxOffset: 5000), 296)
        XCTAssertEqual(target(.paging, proposed: -2000, current: 888, v: -5, maxOffset: 5000), 592)
        XCTAssertEqual(target(.paging, proposed: -2000, current: 800, v: -5, maxOffset: 5000), 592)
    }

    func testPagingSlowReleasePastHalfGoesToNextPage() {
        XCTAssertEqual(target(.paging, proposed: 180, current: 180), 296)
        XCTAssertEqual(target(.paging, proposed: 100, current: 100), 0)
    }

    func testPagingFlickBackwardReturnsToPreviousPage() {
        XCTAssertEqual(target(.paging, proposed: 330, current: 320, v: -1), 296)
        XCTAssertEqual(target(.paging, proposed: 300, current: 296, v: -1), 0)
    }
}

@MainActor
final class ShelfScrollSurfaceSnapTests: XCTestCase {
    private func configured() -> ShelfScrollSurface {
        let s = ShelfScrollSurface()
        s.configure(viewport: CGSize(width: 300, height: 100), contentWidth: 1000, restoredOffsetX: 0)
        return s
    }

    private func release(_ s: ShelfScrollSurface, proposed: CGFloat, v: CGFloat) -> CGFloat {
        var point = CGPoint(x: proposed, y: 0)
        s.scrollViewWillEndDragging(s, withVelocity: CGPoint(x: v, y: 0), targetContentOffset: &point)
        return point.x
    }

    func testModeIsAppliedAndRedirectsTarget() {
        let s = configured()
        s.applySnap(.leadingBoundary, cardWidth: 140, spacing: 8)
        XCTAssertEqual(release(s, proposed: 200, v: 0), 148)
        XCTAssertEqual(s.decelerationRate, .fast)
    }

    func testContinuousLeavesTargetAlone() {
        let s = configured()
        XCTAssertEqual(release(s, proposed: 200, v: 0), 200)
        XCTAssertEqual(s.decelerationRate, .normal)
    }

    func testResetClearsSnap() {
        let s = configured()
        s.applySnap(.paging, cardWidth: 140, spacing: 8)
        s.reset()
        XCTAssertEqual(s.snap, ShelfScrollSurface.Snap())
        XCTAssertEqual(s.decelerationRate, .normal)
        s.configure(viewport: CGSize(width: 300, height: 100), contentWidth: 1000, restoredOffsetX: 0)
        XCTAssertEqual(release(s, proposed: 200, v: 0), 200)
    }
}
#endif
