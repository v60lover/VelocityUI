// FeedScrollViewSpanGridTests.swift

#if canImport(UIKit)
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

/// FeedScrollView driven by a `SpanGridLayoutProvider`: a 3x1 promo at item 7 in a 3-column grid
/// of 100pt columns (302pt wide, 1pt spacing).
@MainActor
final class FeedScrollViewSpanGridTests: XCTestCase {

    struct TestItem: Identifiable, Sendable {
        let id: Int
    }

    private let promoID = 7

    private func makeFeed(rowHeight: CGFloat?, viewportHeight: CGFloat = 812) -> FeedScrollView<TestItem> {
        let dc = DimensionCache()
        let videoPrep = VideoPreparationActor()
        let env = RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(dimensionCache: dc), gifActor: GIFActor(),
            videoController: VideoController(videoPreparation: videoPrep),
            videoPreparation: videoPrep, bitmapCache: BitmapCache())
        let feed = FeedScrollView<TestItem>(
            environment: env, frame: CGRect(x: 0, y: 0, width: 302, height: viewportHeight),
            layoutProvider: SpanGridLayoutProvider(columns: 3, spacing: 1, rowHeight: rowHeight))
        feed.cellBuilder = { _ in AsyncImageNode(url: nil, aspectRatio: 1) }
        let promoID = promoID
        feed.spanForItem = { $0.id == promoID ? GridSpan(columns: 3) : .one }
        feed.items = (0..<30).map { TestItem(id: $0) }
        feed.layoutSubviews()
        return feed
    }

    func testPromoWaitsForTheRowAndContentHeightIsTheLowestEdge() throws {
        let feed = makeFeed(rowHeight: 100)
        XCTAssertEqual(feed._debugResolvedFrame(at: 7), CGRect(x: 0, y: 303, width: 302, height: 100),
                       "8 and 9 fill row 2, so the promo takes row 3")
        XCTAssertEqual(feed._debugResolvedFrame(at: 8)?.minY, 202)
        XCTAssertEqual(feed._debugResolvedFrame(at: 10)?.minY, 404)
        let lowest = feed.resolvedFrames.map(\.maxY).max() ?? 0
        XCTAssertEqual(feed.contentSize.height, lowest, accuracy: 0.01)
    }

    func testVisibleRangeComesFromTheSpanIndex() {
        let feed = makeFeed(rowHeight: 100, viewportHeight: 150)
        XCTAssertNotNil(feed.spanGridState)
        feed.contentOffset = CGPoint(x: 0, y: 310)
        feed.layoutSubviews()
        let range = feed._testHooks.lastVisibleRange
        let visible = feed.resolvedFrames.indices.filter {
            feed.resolvedFrames[$0].maxY > 310 && feed.resolvedFrames[$0].minY < 460
        }
        XCTAssertEqual(Set(visible), [7, 10, 11, 12], "promo row and the row below")
        for i in visible { XCTAssertTrue(range.contains(i), "\(i) visible but outside \(range)") }
        XCTAssertFalse(range.contains(0), "rows far above stay out")
    }

    func testTapOnThePromoReturnsThePromoItem() {
        let feed = makeFeed(rowHeight: 100, viewportHeight: 150)
        feed.contentOffset = CGPoint(x: 0, y: 310)
        feed.layoutSubviews()
        var tapped: Int?
        feed.onTap = { item, _ in tapped = item.id }
        feed.handleTap(at: CGPoint(x: 250, y: 350))
        XCTAssertEqual(tapped, promoID, "the right third of the promo row belongs to the promo, not item 9")
    }

    /// Variable row height: growing a tile in row 2 moves the promo row, and both the cached
    /// visibility arrays and the content height follow.
    func testRefineMovesLaterRowsAndKeepsTheIndexInSync() throws {
        let feed = makeFeed(rowHeight: nil)
        let before = try XCTUnwrap(feed._debugResolvedFrame(at: 7))
        let row2Height = try XCTUnwrap(feed._debugResolvedFrame(at: 8)).height
        let heightBefore = feed.naturalContentHeight()

        let delta = feed.refineFrame(at: 8, newHeight: row2Height + 30)

        XCTAssertEqual(delta, 30, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(feed._debugResolvedFrame(at: 7)).minY, before.minY + 30, accuracy: 0.01)
        XCTAssertEqual(feed.naturalContentHeight(), heightBefore + 30, accuracy: 0.01)
        let rebuilt = SpanVisibilityIndex(frames: feed.resolvedFrames)
        XCTAssertEqual(feed.spanGridState?.visibility.runningMaxBottom, rebuilt.runningMaxBottom)
        XCTAssertEqual(feed.spanGridState?.visibility.suffixMinTop, rebuilt.suffixMinTop)
    }

    func testOtherProvidersKeepNoSpanState() {
        let dc = DimensionCache()
        let videoPrep = VideoPreparationActor()
        let env = RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(dimensionCache: dc), gifActor: GIFActor(),
            videoController: VideoController(videoPreparation: videoPrep),
            videoPreparation: videoPrep, bitmapCache: BitmapCache())
        let feed = FeedScrollView<TestItem>(
            environment: env, frame: CGRect(x: 0, y: 0, width: 302, height: 812),
            layoutProvider: GridLayoutProvider(columns: 3, spacing: 1))
        feed.cellBuilder = { _ in AsyncImageNode(url: nil, aspectRatio: 1) }
        feed.items = (0..<9).map { TestItem(id: $0) }
        feed.layoutSubviews()
        XCTAssertNil(feed.spanGridState)
    }
}
#endif
