// SpanGridMeasureTests.swift

#if canImport(UIKit)
import XCTest
import SwiftUI
@_spi(Diagnostics) @testable import VelocityUI

private struct SpanItem: Identifiable, Sendable, Equatable {
    let id: Int
}

private struct SpanCell: RenderView {
    let item: SpanItem
    var renderBody: AsyncImageNode { AsyncImageNode(url: nil, aspectRatio: 1) }
}

/// Step 3 of the span grid: a wide tile is measured at its drawn width, the public DSL reaches
/// FeedScrollView, and VoiceOver reads tiles in screen order. 3 columns of 100pt, 1pt spacing.
@MainActor
final class SpanGridMeasureTests: XCTestCase {

    private let promoID = 7

    private func makeEnvironment() -> RenderEnvironment {
        let dc = DimensionCache()
        let videoPrep = VideoPreparationActor()
        return RenderEnvironment(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), dimensionCache: dc,
            imageActor: ImageActor(dimensionCache: dc), gifActor: GIFActor(),
            videoController: VideoController(videoPreparation: videoPrep),
            videoPreparation: videoPrep, bitmapCache: BitmapCache())
    }

    private func makeFeed(rowHeight: CGFloat?, viewportHeight: CGFloat = 812) -> FeedScrollView<SpanItem> {
        let feed = FeedScrollView<SpanItem>(
            environment: makeEnvironment(), frame: CGRect(x: 0, y: 0, width: 302, height: viewportHeight),
            layoutProvider: SpanGridLayoutProvider(columns: 3, spacing: 1, rowHeight: rowHeight))
        feed.cellBuilder = { _ in AsyncImageNode(url: nil, aspectRatio: 1) }
        let promoID = promoID
        feed.spanForItem = { $0.id == promoID ? GridSpan(columns: 3) : .one }
        feed.items = (0..<30).map { SpanItem(id: $0) }
        feed.layoutSubviews()
        return feed
    }

    // MARK: - Widths

    func testMeasureWidthsPerIndex() {
        let widths = MeasureWidths(base: 100, spacing: 1, columnSpans: [1, 3, 2])
        XCTAssertEqual(widths.width(at: 0), 100)
        XCTAssertEqual(widths.width(at: 1), 302)
        XCTAssertEqual(widths.width(at: 2), 201)
        XCTAssertEqual(widths.width(at: 9), 100, "past the spans: base width")
        XCTAssertEqual(MeasureWidths.uniform(80).width(at: 4), 80)
    }

    /// Flexible rows: the promo's first estimate comes from its full width (aspect 1 -> 302pt
    /// tall), not the 100pt column it would get from a single feed-wide width.
    func testPromoIsEstimatedAndKeyedAtItsFullWidth() throws {
        let feed = makeFeed(rowHeight: nil)
        XCTAssertEqual(feed.measureWidth(for: 302, at: promoID), 302)
        XCTAssertEqual(feed.measureWidth(for: 302, at: 8), 100)
        XCTAssertEqual(try XCTUnwrap(feed._debugResolvedFrame(at: promoID)).height, 302, accuracy: 0.5)
        XCTAssertEqual(feed.measureWidths(for: 302).width(at: promoID), 302)
    }

    /// The pipeline measures the promo at 302pt: its committed layout is 302pt wide.
    func testPipelineCommitsThePromoAtItsFullWidth() async throws {
        let feed = makeFeed(rowHeight: nil)
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        var promo: CellEntry?
        var neighbour: CellEntry?
        while ContinuousClock.now < deadline, promo == nil || neighbour == nil {
            await Task.yield()
            feed.layoutSubviews()
            promo = feed.workingRange.entry(at: promoID)
            neighbour = feed.workingRange.entry(at: 8)
        }
        XCTAssertEqual(try XCTUnwrap(promo, "the pipeline must commit the promo").layout.totalFrame.width, 302, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(neighbour, "and its neighbour").layout.totalFrame.width, 100, accuracy: 0.5)
        feed.cancelInFlightWork()
    }

    // MARK: - VoiceOver

    /// The promo (index 7) sits below 8 and 9, so VoiceOver reaches it after them.
    func testAccessibilityElementsFollowScreenOrder() throws {
        let feed = makeFeed(rowHeight: 100)
        let elements = try XCTUnwrap(feed.interactionOverlay.accessibilityElements as? [UIAccessibilityElement])
        let order = elements.compactMap { element in
            feed.accessibilityElementsByIndex.first { $0.value === element }?.key
        }
        let promoAt = try XCTUnwrap(order.firstIndex(of: promoID))
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: 9)), promoAt)
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: 6)), try XCTUnwrap(order.firstIndex(of: 8)))
        XCTAssertEqual(Array(order.prefix(3)), [0, 1, 2])
    }

    // MARK: - DSL

    private func makeView(_ feed: AsyncFeed<SpanItem, SpanCell>) -> FeedScrollView<SpanItem> {
        let coordinator = feed.makeCoordinator()
        let view = feed._testMakeUIView(coordinator: coordinator)
        view.frame = CGRect(x: 0, y: 0, width: 302, height: 812)
        feed._testUpdateUIView(uiView: view, coordinator: coordinator)
        view.layoutSubviews()
        return view
    }

    func testGridSpanSwitchesThePlainGridToTheSpanGrid() throws {
        let promoID = promoID
        let feed = AsyncFeed(items: (0..<12).map { SpanItem(id: $0) }, environment: makeEnvironment(),
                             layout: .grid(columns: 3, spacing: 1)) { SpanCell(item: $0) }
            .gridSpan { $0.id == promoID ? GridSpan(columns: 3) : .one }
        let view = makeView(feed)
        XCTAssertTrue(view.layoutProvider is SpanGridLayoutProvider)
        XCTAssertEqual(try XCTUnwrap(view._debugResolvedFrame(at: promoID)).width, 302, accuracy: 0.01)
    }

    func testPlainGridWithoutSpansKeepsGridLayoutProvider() {
        let feed = AsyncFeed(items: (0..<6).map { SpanItem(id: $0) }, environment: makeEnvironment(),
                             layout: .grid(columns: 3, spacing: 1)) { SpanCell(item: $0) }
        XCTAssertTrue(makeView(feed).layoutProvider is GridLayoutProvider)
    }

    func testFixedRowHeightAllowsATwoByTwoTile() throws {
        let feed = AsyncFeed(items: (0..<8).map { SpanItem(id: $0) }, environment: makeEnvironment(),
                             layout: .grid(columns: 3, spacing: 1, rowHeight: .fixed(100))) { SpanCell(item: $0) }
            .gridSpan { $0.id == 3 ? GridSpan(columns: 2, rows: 2) : .one }
        let view = makeView(feed)
        XCTAssertEqual(view._debugResolvedFrame(at: 3), CGRect(x: 0, y: 101, width: 201, height: 201))
        XCTAssertEqual(view._debugResolvedFrame(at: 5), CGRect(x: 202, y: 202, width: 100, height: 100))
    }
}
#endif
