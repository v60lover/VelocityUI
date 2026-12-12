// GridRefineIntegrationTests.swift

#if canImport(UIKit)
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

/// Variable-height grid tiles whose real height only arrives from the async measure pass, so
/// `FeedScrollView` must fold each measured height into `resolvedFrames` through
/// `LayoutProvider.refineFrame` — the case square image tiles never exercise.
@MainActor
final class GridRefineIntegrationTests: XCTestCase {

    nonisolated override class func tearDown() {
        Thread.sleep(forTimeInterval: 1.0)
        super.tearDown()
    }

    struct TextTile: Identifiable, Sendable {
        let id: Int
        let text: String
    }

    private func makeEnvironment() -> RenderEnvironment {
        let dc = DimensionCache()
        let videoPrep = VideoPreparationActor()
        return RenderEnvironment(
            textPool: TextMeasurementPool(),
            layoutCache: LayoutCache(),
            dimensionCache: dc,
            imageActor: ImageActor(dimensionCache: dc),
            gifActor: GIFActor(),
            videoController: VideoController(videoPreparation: videoPrep),
            videoPreparation: videoPrep,
            bitmapCache: BitmapCache()
        )
    }

    private func makeTiles(count: Int) -> [TextTile] {
        (0..<count).map { i in
            let words = 2 + (i * 7) % 40
            return TextTile(id: i, text: (0..<words).map { "w\(i)_\($0)" }.joined(separator: " "))
        }
    }

    func testVariableHeightTilesSettleWithoutOverlapAndExactContentHeight() async {
        let columns = 3
        let spacing: CGFloat = 8
        let provider = GridLayoutProvider(columns: columns, spacing: spacing)
        let feed = FeedScrollView<TextTile>(
            environment: makeEnvironment(),
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            layoutProvider: provider
        )
        feed.cellBuilder = { TextNode($0.text) }
        let items = makeTiles(count: 60)
        feed.items = items
        feed.layoutSubviews()

        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        while ContinuousClock.now < deadline {
            feed.layoutSubviews()
            let vr = feed._lastVisibleRange
            if !vr.isEmpty,
               feed._workingRangeMissCount(from: vr.lowerBound, to: vr.upperBound) == 0,
               feed._pendingFragmentIndicesCount == 0 { break }
            await Task.yield()
        }
        feed.layoutSubviews()

        let vr = feed._lastVisibleRange
        XCTAssertFalse(vr.isEmpty)
        let all = (0..<items.count).map { feed._debugResolvedFrame(at: $0) ?? .zero }

        let heights = Set(vr.map { all[$0].height.rounded() })
        XCTAssertGreaterThan(heights.count, 1, "fixture must produce ragged tile heights")

        for i in vr {
            XCTAssertEqual(all[i].minY, all[(i / columns) * columns].minY, accuracy: 0.5, "tile \(i) not top-aligned with its row")
            for j in vr where j > i {
                XCTAssertFalse(all[i].intersects(all[j]), "tiles \(i) and \(j) overlap: \(all[i]) vs \(all[j])")
            }
        }

        let expected = provider.contentHeight(for: all)
        XCTAssertEqual(feed.contentSize.height, expected, accuracy: 1,
                       "contentSize.height must equal the provider's contentHeight for the resolved frames")

        await drainFeedWork(feed)
    }
}
#endif
