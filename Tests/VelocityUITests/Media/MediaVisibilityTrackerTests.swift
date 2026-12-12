// MediaVisibilityTrackerTests.swift

#if canImport(UIKit)
import XCTest
import CoreGraphics
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class MediaVisibilityTrackerTests: XCTestCase {

    private let viewport = CGRect(x: 0, y: 0, width: 100, height: 100)

    // MARK: - Fraction math

    func testFullyVisibleIsOne() {
        let f = MediaVisibilityMath.fraction(of: CGRect(x: 0, y: 10, width: 50, height: 40), clippedTo: viewport)
        XCTAssertEqual(f, 1, accuracy: 1e-9)
    }

    func testHalfVisibleIsHalf() {
        let f = MediaVisibilityMath.fraction(of: CGRect(x: 0, y: 80, width: 50, height: 40), clippedTo: viewport)
        XCTAssertEqual(f, 0.5, accuracy: 1e-9)
    }

    func testOffscreenIsZero() {
        let f = MediaVisibilityMath.fraction(of: CGRect(x: 0, y: 300, width: 50, height: 40), clippedTo: viewport)
        XCTAssertEqual(f, 0)
        XCTAssertEqual(MediaVisibilityMath.fraction(of: .zero, clippedTo: viewport), 0, "empty frame")
    }

    func testFragmentTallerThanViewport() {
        let f = MediaVisibilityMath.fraction(of: CGRect(x: 0, y: -100, width: 100, height: 300), clippedTo: viewport)
        XCTAssertEqual(f, 1.0 / 3.0, accuracy: 1e-9)
    }

    func testInsetContentUsesFragmentFrameNotCellFrame() {
        let inset = CGRect(x: 20, y: 90, width: 60, height: 20)
        XCTAssertEqual(MediaVisibilityMath.fraction(of: inset, clippedTo: viewport), 0.5, accuracy: 1e-9)
    }

    func testTwoClipsIntersectBoth() {
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let shelf = CGRect(x: 0, y: 0, width: 60, height: 100)
        let feed = CGRect(x: 0, y: 50, width: 100, height: 100)
        XCTAssertEqual(MediaVisibilityMath.fraction(of: frame, clippedTo: shelf, feed), 0.3, accuracy: 1e-9)
    }

    func testBucketsFloorInTenths() {
        XCTAssertEqual(MediaVisibilityMath.bucket(for: 0), 0)
        XCTAssertEqual(MediaVisibilityMath.bucket(for: 0.099), 0)
        XCTAssertEqual(MediaVisibilityMath.bucket(for: 0.3), 3)
        XCTAssertEqual(MediaVisibilityMath.bucket(for: 0.7), 7)
        XCTAssertEqual(MediaVisibilityMath.bucket(for: 0.999), 9)
        XCTAssertEqual(MediaVisibilityMath.bucket(for: 1), 10)
        XCTAssertEqual(MediaVisibilityMath.bucket(for: 1.5), 10)
    }

    // MARK: - Change-only delivery

    private func key(_ i: Int) -> BlockKey { BlockKey(itemID: i, index: 0) }

    func testMountThenBucketChangesOnly() {
        let sink = RecordingMediaSink()
        let tracker = MediaVisibilityTracker(sink: sink)
        let k = key(1)
        for fraction in [0.52, 0.55, 0.58, 0.61, 0.62] as [CGFloat] {
            tracker.beginPass()
            tracker.report(k, kind: .video, fraction: fraction)
            tracker.endPass()
        }
        XCTAssertEqual(sink.events, [.mount(k, .video), .bucket(k, 5), .bucket(k, 6)])
    }

    func testZeroFractionMountEmitsNoBucket() {
        let sink = RecordingMediaSink()
        let tracker = MediaVisibilityTracker(sink: sink)
        tracker.beginPass()
        tracker.report(key(1), kind: .gif, fraction: 0)
        tracker.endPass()
        XCTAssertEqual(sink.events, [.mount(key(1), .gif)])
    }

    func testUnreportedKeyUnmountsAtEndOfPass() {
        let sink = RecordingMediaSink()
        let tracker = MediaVisibilityTracker(sink: sink)
        tracker.beginPass()
        tracker.report(key(1), kind: .video, fraction: 1)
        tracker.report(key(2), kind: .video, fraction: 1)
        tracker.endPass()
        tracker.beginPass()
        tracker.report(key(1), kind: .video, fraction: 1)
        tracker.keepIfTracked(key(3))
        tracker.endPass()
        XCTAssertEqual(sink.events.last, .unmount(key(2)))
        XCTAssertEqual(sink.events(for: key(1)), [.mount(key(1), .video), .bucket(key(1), 10)])
    }

    func testUnmountAllPairsEveryMount() {
        let sink = RecordingMediaSink()
        let tracker = MediaVisibilityTracker(sink: sink)
        tracker.beginPass()
        tracker.report(key(1), kind: .video, fraction: 0.4)
        tracker.report(key(2), kind: .gif, fraction: 0.4)
        tracker.endPass()
        tracker.unmountAll()
        XCTAssertTrue(tracker.isEmpty)
        let unmounts = sink.events.filter { if case .unmount = $0 { return true } else { return false } }
        XCTAssertEqual(unmounts.count, 2)
    }
}
#endif
