// ShelfAppearanceTapTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

/// A tap on a shelf card right after an appearance-only change (an icon toggle) must still
/// reach the card's node, while the feed waits for the pipeline to re-commit the row.
@MainActor
final class ShelfAppearanceTapTests: XCTestCase {
    private struct Row: Identifiable, Sendable {
        let id: Int
        var saved = false
        var withPhoto = false
    }

    private static let photoURL = URL(string: "https://example.invalid/card.jpg")!

    private func makeFeed() -> FeedScrollView<Row> {
        let feed = FeedScrollView<Row>(
            environment: RenderEnvironment(), frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        feed.itemEquals = { $0.id == $1.id && $0.saved == $1.saved && $0.withPhoto == $1.withPhoto }
        feed.cellBuilder = { row in
            VStackNode {
                TextNode("Shelf")
                ShelfNode(items: Array(0..<6), id: \.self) { card in
                    VStackNode {
                        if row.withPhoto { AsyncImageNode(url: Self.photoURL, aspectRatio: 2) }
                        TextNode("Card \(card)")
                        IconNode(systemName: row.saved ? "bookmark.fill" : "bookmark", size: 24)
                            .action("save-\(card)")
                    }
                }.shelfHeight(220).cardWidth(120)
            }
        }
        return feed
    }

    func testTapOnAShelfCardRightAfterAnIconToggleStillHitsTheIcon() async throws {
        let feed = makeFeed()
        var taps: [ActionID] = []
        var rowTaps = 0
        feed.onNodeTap = { _, action, _ in taps.append(action) }
        feed.onTap = { _, _ in rowTaps += 1 }
        feed.items = [Row(id: 0)]

        // The icon sits below the card's text line; probe down the card until it is hit.
        var iconPoint: CGPoint?
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while iconPoint == nil, ContinuousClock.now < deadline {
            feed.layoutSubviews()
            if let host = feed.shelves.hosts.values.first {
                for dy in stride(from: CGFloat(1), to: 160, by: 2)
                where host.controller.actionHit(atContentPoint: CGPoint(x: 12, y: dy))?.actionID == ActionID("save-0") {
                    iconPoint = CGPoint(x: host.frame.minX + 12, y: host.frame.minY + dy)
                    break
                }
            }
            await feed.pipeline.waitForCurrentPrefetch()
            await Task.yield()
        }
        let point = try XCTUnwrap(iconPoint, "Precondition: the shelf card's icon must be hit-testable")

        feed.handleTap(at: point)
        feed.items = [Row(id: 0, saved: true)]
        feed.layoutSubviews()
        // The appearance change is still waiting for the pipeline to re-commit the row.
        XCTAssertFalse(feed.shelves.hosts.isEmpty, "The shelf must stay hosted (no blink) during the re-commit")
        feed.handleTap(at: point)

        XCTAssertEqual(taps, [ActionID("save-0"), ActionID("save-0")],
            "A tap while the toggled row is re-committing must still reach the shelf card's icon")
        XCTAssertEqual(rowTaps, 0, "The tap must not fall through to the whole row")
        await drainFeedWork(feed)
    }

    func testIconToggleRepaintsTheShelfCardInTheSameUpdatePass() async throws {
        let feed = makeFeed()
        feed.items = [Row(id: 0)]
        let filled = IconSource.system("bookmark.fill"), outline = IconSource.system("bookmark")
        func paintedIcons() -> [IconSource] {
            feed.shelves.hosts.values.first?.controller.visibleCells[0]?.iconByIdentity.values.map(\.source) ?? []
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while paintedIcons() != [outline], ContinuousClock.now < deadline {
            feed.layoutSubviews()
            await feed.pipeline.waitForCurrentPrefetch()
            await Task.yield()
        }
        XCTAssertEqual(paintedIcons(), [outline], "Precondition: the card's outline bookmark must be painted")

        feed.items = [Row(id: 0, saved: true)]
        feed.layoutSubviews()

        XCTAssertEqual(paintedIcons(), [filled], "The toggled card must show the filled bookmark in the same pass")
        await drainFeedWork(feed)
    }

    func testIconToggleDoesNotRestartTheShelfCardsImageFetch() async throws {
        let feed = makeFeed()
        feed.items = [Row(id: 0, withPhoto: true)]
        func handles() -> [MediaHandle] {
            feed.shelves.hosts.values.first?.controller.visibleCells[0]?._debugMediaHandles ?? []
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while handles().isEmpty, ContinuousClock.now < deadline {
            feed.layoutSubviews()
            await feed.pipeline.waitForCurrentPrefetch()
            await Task.yield()
        }
        let before = handles()
        XCTAssertFalse(before.isEmpty, "Precondition: the card's image fetch must be running")

        feed.items = [Row(id: 0, saved: true, withPhoto: true)]
        let filled = IconSource.system("bookmark.fill")
        let repaintDeadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < repaintDeadline, !(feed.shelves.hosts.values.first?.controller.visibleCells[0]?
            .iconByIdentity.values.contains { $0.source == filled } ?? false) {
            feed.layoutSubviews()
            await feed.pipeline.waitForCurrentPrefetch()
            await Task.yield()
        }

        let after = handles()
        XCTAssertEqual(after.count, before.count, "An icon toggle must not add image fetches")
        XCTAssertTrue(zip(before, after).allSatisfy { $0 === $1 }, "An icon toggle must not restart the card's image fetch")
        await drainFeedWork(feed)
    }
}
#endif
