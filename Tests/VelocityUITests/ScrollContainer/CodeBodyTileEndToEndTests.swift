// CodeBodyTileEndToEndTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@testable import VelocityUI

/// A sealed 300-line fence mounts as viewport-scoped tiles: scrolling reveals the rest, nothing
/// stored is over budget, and horizontal code scroll works across every mounted tile.
@MainActor
final class CodeBodyTileEndToEndTests: XCTestCase {
    private struct Message: Identifiable, Sendable {
        let id: Int
        var parser: IncrementalMarkdownParser
    }

    private func makeFeed() -> (FeedScrollView<Message>, RenderEnvironment) {
        let environment = RenderEnvironment()
        let feed = FeedScrollView<Message>(environment: environment, frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        feed.cellBuilder = { message in VStackNode(alignment: .leading, spacing: 4) { message.parser.renderNodes } }
        var parser = IncrementalMarkdownParser()
        let fence = (0..<300).map { "let value\($0) = compute(\($0), \"token\($0)\") // long enough to scroll sideways \($0)\n" }.joined()
        parser.append("Intro paragraph.\n\n```swift\n" + fence + "```\n\nOutro paragraph.\n\n")
        feed.items = [Message(id: 0, parser: parser)]
        return (feed, environment)
    }

    private func body(_ feed: FeedScrollView<Message>) -> Fragment? {
        feed._debugFragments(at: 0).first { fragment in
            guard case .text(let d) = fragment.content, case .body = d.codeBlockRole else { return false }
            return true
        }
    }

    private func settle(_ feed: FeedScrollView<Message>, until done: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        while ContinuousClock.now < deadline {
            feed.layoutSubviews()
            await feed.pipeline.waitForCurrentPrefetch()
            if done() { return true }
            await Task.yield()
        }
        return false
    }

    /// Chunk layers of the body that intersect the visible part of the cell.
    private func visibleChunks(_ feed: FeedScrollView<Message>, _ body: Fragment) -> [(frame: CGRect, hasImage: Bool)] {
        let cellTop = feed._debugResolvedFrame(at: 0)?.minY ?? 0
        let visible = CGRect(x: 0, y: feed.contentOffset.y - cellTop, width: 390, height: feed.bounds.height)
        return feed._debugChunkLayers(at: 0, fragmentID: body.id).filter {
            $0.frame.offsetBy(dx: 0, dy: body.frame.minY).intersects(visible)
        }
    }

    func testSealedFence_mountsViewportTiles_scrollRevealsRest_horizontalScrollSpansTiles() async throws {
        let (feed, environment) = makeFeed()
        feed.layoutSubviews()
        let fragmentReady = await settle(feed) { self.body(feed) != nil }
        XCTAssertTrue(fragmentReady)
        let body = try XCTUnwrap(body(feed))
        let grid = try XCTUnwrap(TextTileGrid(blockHeight: body.frame.height, scale: max(1, feed.traitCollection.displayScale)))
        XCTAssertGreaterThan(grid.count, 20, "a 300-line fence is many tiles")

        // Top of the fence: the viewport tiles paint, far tiles are not resident.
        feed.contentOffset.y = max(0, body.frame.minY - 100)
        let topPainted = await settle(feed) { !self.visibleChunks(feed, body).isEmpty && self.visibleChunks(feed, body).allSatisfy(\.hasImage) }
        XCTAssertTrue(topPainted, "visible tiles paint at the top of the fence")
        let all = feed._debugChunkLayers(at: 0, fragmentID: body.id)
        XCTAssertLessThan(all.filter(\.hasImage).count, grid.count / 2, "only tiles near the viewport are painted")
        let refs = environment.visibleBlockStore.debugImageSnapshot().refs + environment.frozenBitmapStore.debugImageSnapshot().refs
        XCTAssertLessThanOrEqual(refs.map(\.bytes).max() ?? 0, 4 * 1024 * 1024, "no stored bitmap is bigger than a tile")
        let scale = max(1, feed.traitCollection.displayScale)
        let wholeBytes = Int((all.map(\.frame.width).max() ?? 0) * scale) * Int(body.frame.height * scale) * 4
        let resident = environment.visibleBlockStore.currentByteTotal + environment.frozenBitmapStore.currentByteTotal
        print("CODE_TILES resident=\(resident) whole=\(wholeBytes) tiles=\(grid.count) painted=\(all.filter(\.hasImage).count)")
        XCTAssertLessThan(resident * 4, wholeBytes, "resident tile bytes are a small part of one whole-body bitmap")

        // Deep in the fence: scrolling reveals tiles that were not there before.
        feed.contentOffset.y = min(max(0, feed.contentSize.height - feed.bounds.height), body.frame.minY + body.frame.height * 0.6)
        let deepPainted = await settle(feed) { !self.visibleChunks(feed, body).isEmpty && self.visibleChunks(feed, body).allSatisfy(\.hasImage) }
        XCTAssertTrue(deepPainted, "scrolling down paints the newly visible tiles")

        // Horizontal scroll shifts every mounted tile together and survives a relayout.
        feed._debugSetCodeBodyOffset(60, at: 0, fragmentID: body.id)
        feed.layoutSubviews()
        XCTAssertEqual(feed._debugCodeBodyOffset(at: 0, fragmentID: body.id), 60)
        let widths = Set(feed._debugChunkLayers(at: 0, fragmentID: body.id).map(\.frame.width))
        XCTAssertEqual(widths.count, 1, "all tiles share one canvas width so they scroll as one")
        XCTAssertGreaterThan(widths.first ?? 0, 390 - 32, "content is wider than the clip, so it can scroll")
    }
}
#endif
