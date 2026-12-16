// FeedZoomSourceTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

/// A zoom transition asks the feed, through `FeedZoomSource`, where an item's cell is, what it
/// shows, and to hide it while a card stands in for it.
@MainActor
final class FeedZoomSourceTests: XCTestCase {
    private struct Tile: Identifiable, Sendable {
        let id: Int
    }

    /// 40 square image tiles (390 pt each) in a 390×800 feed placed 50 pt down a window, so
    /// window and content coordinates differ.
    /// `inset` pads the photo inside its cell, so the photo and the cell rects differ.
    private func makeFeed(inset: CGFloat? = nil) -> (FeedScrollView<Tile>, UIWindow) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 900))
        window.isHidden = false
        let feed = FeedScrollView<Tile>(
            environment: RenderEnvironment(),
            frame: CGRect(x: 0, y: 50, width: 390, height: 800),
            warmWindow: .items(ahead: 2, behind: 2),
            estimatedItemHeight: 390
        )
        feed.itemEquals = { $0.id == $1.id }
        if let inset {
            feed.cellBuilder = { _ in AsyncImageNode(url: nil, aspectRatio: 1.0).padding(inset) }
        } else {
            feed.cellBuilder = { _ in AsyncImageNode(url: nil, aspectRatio: 1.0) }
        }
        window.addSubview(feed)
        feed.items = (0..<40).map { Tile(id: $0) }
        feed.layoutSubviews()
        return (feed, window)
    }

    private func settle(_ feed: FeedScrollView<Tile>, until done: () -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline, !done() {
            await feed.pipeline.waitForCurrentPrefetch()
            await Task.yield()
            feed.layoutSubviews()
        }
    }

    private func scroll(_ feed: FeedScrollView<Tile>, toY y: CGFloat) {
        feed.contentOffset.y = y
        feed.layoutSubviews()
    }

    func testHiddenItemStaysHiddenAcrossCellReuse() async throws {
        let (feed, window) = makeFeed()
        let source = FeedZoomSource<Int>()
        feed.zoomSource = source

        source.setHidden(true, for: 1)
        XCTAssertEqual(feed.visibleCells[1]?.layer.isHidden, true, "Hiding must apply to the mounted cell at once")
        XCTAssertEqual(feed.visibleCells[0]?.layer.isHidden, false, "Only the hidden item's cell may hide")

        scroll(feed, toY: 390 * 20)
        XCTAssertNil(feed.visibleCells[1], "Item 1 must be recycled for the test to exercise reuse")
        XCTAssertFalse(feed.visibleCells.isEmpty)
        for (index, cell) in feed.visibleCells {
            XCTAssertFalse(cell.layer.isHidden, "A pooled cell reused for item \(index) must not stay hidden")
        }

        scroll(feed, toY: 0)
        XCTAssertEqual(feed.visibleCells[1]?.layer.isHidden, true, "Item 1 must remount hidden")

        source.setHidden(false, for: 1)
        XCTAssertEqual(feed.visibleCells[1]?.layer.isHidden, false, "Showing must apply to the mounted cell at once")
        XCTAssertFalse(source.isHidden(1))
        await drainFeedWork(feed)
        _ = window
    }

    func testShowingAnIDThatIsNotInTheFeedIsANoOp() async {
        let (feed, window) = makeFeed()
        let source = FeedZoomSource<Int>()
        feed.zoomSource = source

        source.setHidden(false, for: 999)
        source.setHidden(true, for: 999)
        XCTAssertTrue(source.isHidden(999), "The source remembers a hidden ID even before it is in the feed")
        source.setHidden(false, for: 999)
        XCTAssertFalse(source.isHidden(999))
        XCTAssertTrue(feed.visibleCells.values.allSatisfy { !$0.layer.isHidden })
        await drainFeedWork(feed)
        _ = window
    }

    func testFrameIsTheCellInWindowCoordinatesAndNilOffScreen() async throws {
        let (feed, window) = makeFeed()
        let source = FeedZoomSource<Int>()
        feed.zoomSource = source
        await settle(feed) { feed.frameMap[1] != nil && !feed._debugFragments(at: 1).isEmpty }

        let content = try XCTUnwrap(feed.frameMap[1])
        let frame = try XCTUnwrap(source.frame(of: 1))
        XCTAssertEqual(frame, feed.convert(content, to: nil), "Frame must be in window coordinates")
        XCTAssertEqual(frame.minY, content.minY + 50, accuracy: 0.5, "The feed's 50 pt window offset must be applied")

        XCTAssertNil(source.frame(of: 999), "An item not in the feed has no frame")
        scroll(feed, toY: 390 * 20)
        XCTAssertNil(source.frame(of: 1), "A cell wholly off screen has no frame")

        feed.removeFromSuperview()
        XCTAssertNil(source.frame(of: 21), "A feed outside any window has no frame")
        await drainFeedWork(feed)
        _ = window
    }

    func testRevealScrollsTheItemFullyOnScreen() async throws {
        let (feed, window) = makeFeed()
        let source = FeedZoomSource<Int>()
        feed.zoomSource = source
        await settle(feed) { !feed._debugFragments(at: 0).isEmpty }
        XCTAssertNil(source.frame(of: 30), "Precondition: item 30 starts off screen")

        source.reveal(30)

        let frame = try XCTUnwrap(source.frame(of: 30), "Reveal must make frame(of:) answer right away")
        let visible = feed.convert(feed.bounds, to: nil)
        XCTAssertTrue(visible.insetBy(dx: -0.5, dy: -0.5).contains(frame), "The revealed cell must be fully visible")
        XCTAssertNotNil(feed.visibleCells[30], "The revealed cell must be mounted")

        let offset = feed.contentOffset
        source.reveal(30)
        XCTAssertEqual(feed.contentOffset, offset, "Revealing a fully visible item must not scroll")
        await drainFeedWork(feed)
        _ = window
    }

    func testSnapshotReturnsTheMediaLayerImage() async throws {
        let (feed, window) = makeFeed()
        let source = FeedZoomSource<Int>()
        feed.zoomSource = source
        await settle(feed) { !feed._debugFragments(at: 1).isEmpty && feed.visibleCells[1] != nil }

        let cell = try XCTUnwrap(feed.visibleCells[1])
        let fragment = try XCTUnwrap(feed._debugFragments(at: 1).first {
            if case .image = $0.content { true } else { false }
        })
        let layer = try XCTUnwrap(cell.sublayers[cell.layerIdentity(for: fragment)])
        let image = try XCTUnwrap(Self.makeImage())
        layer.contents = image

        XCTAssertTrue(source.snapshot(of: 1) === image, "Snapshot must be the image the cell already shows")
        XCTAssertNil(source.snapshot(of: 30), "An unmounted cell has no snapshot")
        await drainFeedWork(feed)
        _ = window
    }

    func testSwitchingSourcesDetachesTheOldOne() async throws {
        let (feed, window) = makeFeed()
        let old = FeedZoomSource<Int>()
        let new = FeedZoomSource<Int>()
        feed.zoomSource = old
        await settle(feed) { feed.frameMap[1] != nil }
        XCTAssertNotNil(old.frame(of: 1))

        old.setHidden(true, for: 1)
        feed.zoomSource = new

        XCTAssertNil(old.frame(of: 1), "A replaced source must stop answering")
        XCTAssertEqual(feed.visibleCells[1]?.layer.isHidden, false, "The new source's hidden set applies, not the old one's")
        XCTAssertNotNil(new.frame(of: 1))
        await drainFeedWork(feed)
        _ = window
    }

    /// A destination feed opens with the tapped item at the top; the last items can only reach
    /// as far as the content allows.
    func testScrollToTopPutsTheCellAtTheVisibleTop() async throws {
        let (feed, window) = makeFeed()
        let source = FeedZoomSource<Int>()
        feed.zoomSource = source
        await settle(feed) { feed.frameMap[1] != nil }

        source.scrollToTop(5)
        let frame = try XCTUnwrap(source.frame(of: 5))
        XCTAssertEqual(frame.minY, 50, accuracy: 0.5, "Item 5 must start at the feed's top edge (window y 50)")

        source.scrollToTop(39)
        let last = try XCTUnwrap(source.frame(of: 39))
        XCTAssertEqual(last.maxY, 850, accuracy: 0.5, "The last item stops at the bottom edge: the offset is clamped")
        await drainFeedWork(feed)
        _ = window
    }

    /// The close of a destination feed starts from the item covering most of the screen.
    func testMostVisibleIsTheCellCoveringMostOfTheScreen() async throws {
        let (feed, window) = makeFeed()
        let source = FeedZoomSource<Int>()
        feed.zoomSource = source
        await settle(feed) { feed.frameMap[1] != nil }

        // Visible content 1270...2070: item 3 shows 290 pt, item 4 all 390 pt, item 5 120 pt.
        scroll(feed, toY: 1270)
        XCTAssertEqual(source.mostVisibleID(), 4)
        await drainFeedWork(feed)
        _ = window
    }

    /// A destination's photo sits inside its cell; the zoom must land on the photo.
    func testHeroFrameIsThePhotoInsideTheCell() async throws {
        let (feed, window) = makeFeed(inset: 20)
        let source = FeedZoomSource<Int>()
        feed.zoomSource = source
        await settle(feed) { !feed._debugFragments(at: 0).isEmpty && feed.visibleCells[0] != nil }

        let cell = try XCTUnwrap(source.frame(of: 0))
        let hero = try XCTUnwrap(source.heroFrame(of: 0))
        XCTAssertEqual(hero.minX, cell.minX + 20, accuracy: 0.5)
        XCTAssertEqual(hero.minY, cell.minY + 20, accuracy: 0.5)
        XCTAssertEqual(hero.width, cell.width - 40, accuracy: 0.5)
        XCTAssertNil(source.heroFrame(of: 30), "An off-screen item has no hero frame")
        await drainFeedWork(feed)
        _ = window
    }

    private static func makeImage() -> CGImage? {
        let context = CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
        context?.setFillColor(UIColor.red.cgColor)
        context?.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return context?.makeImage()
    }
}
#endif
