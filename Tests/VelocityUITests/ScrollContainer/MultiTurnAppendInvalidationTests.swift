#if canImport(UIKit)
import XCTest
import UIKit
@testable import VelocityUI

@MainActor
final class MultiTurnAppendInvalidationTests: XCTestCase {
    private struct Message: Identifiable, Sendable {
        let id: Int
        let text: String
        let accent: Bool
        var revision: Int = 0
    }

    private func makeFeed(
        width: CGFloat = 390,
        height: CGFloat = 600,
        notificationCenter: NotificationCenter = NotificationCenter()
    ) -> FeedScrollView<Message> {
        let feed = FeedScrollView<Message>(
            environment: RenderEnvironment(),
            frame: CGRect(x: 0, y: 0, width: width, height: height),
            warmWindow: .items(ahead: 10, behind: 10),
            notificationCenter: notificationCenter
        )
        feed.itemEquals = {
            $0.id == $1.id && $0.text == $1.text && $0.accent == $1.accent && $0.revision == $1.revision
        }
        feed.cellBuilder = { message in
            TextNode(
                message.text,
                color: message.accent ? VColorDescriptor(red: 0.1, green: 0.2, blue: 0.9, alpha: 1) : .primary
            )
        }
        return feed
    }

    private func waitForItems(_ feed: FeedScrollView<Message>, seconds: Double = 10) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while ContinuousClock.now < deadline {
            feed.layoutSubviews()
            await feed.pipeline.waitForCurrentPrefetch()
            if feed._workingRangeMissCount(from: 0, to: feed.items.count) == 0,
               feed.items.indices.allSatisfy({ !feed._debugFragments(at: $0).isEmpty }) {
                feed.layoutSubviews()
                await feed.pipeline.waitForCurrentPrefetch()
                return
            }
            await Task.yield()
        }
        XCTFail("All message layouts must commit before the deadline")
    }

    private func waitForHeightGrowth(
        _ feed: FeedScrollView<Message>, index: Int, over baseline: CGFloat, seconds: Double = 10
    ) async -> CGFloat? {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while ContinuousClock.now < deadline {
            feed.layoutSubviews()
            await feed.pipeline.waitForCurrentPrefetch()
            if let height = feed._debugResolvedFrame(at: index)?.height, height > baseline { return height }
            await Task.yield()
        }
        return nil
    }

    private func text(at index: Int, in feed: FeedScrollView<Message>) -> String {
        feed._debugFragments(at: index).compactMap { fragment in
            guard case .text(let descriptor) = fragment.content else { return nil }
            return descriptor.content
        }.joined(separator: "\n")
    }

    /// Right after a remapping pass every slot is either empty (waiting for the pipeline) or holds
    /// its own new item's text — never the text that used to live at that index. Visible slots may
    /// already be refilled inline from `LayoutCache`, so a miss count is not the invariant.
    private func assertNoStaleSlots(
        _ feed: FeedScrollView<Message>, expected: [String], _ message: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        for (index, want) in expected.enumerated() {
            let got = text(at: index, in: feed)
            XCTAssertTrue(got.isEmpty || got == want,
                "\(message): slot \(index) holds \"\(got)\", expected \"\(want)\" or nothing",
                file: file, line: line)
        }
    }

    private func repeated(_ label: String, count: Int = 120) -> String {
        Array(repeating: label, count: count).joined(separator: " ")
    }

    func testAppendDuringOffscreenEditRetainsUnchangedGeometryAndRefreshesChangedMessage() async throws {
        let feed = makeFeed(width: 390, height: 220)
        let unchangedText = repeated("unchanged-answer")
        let editedText = repeated("old-user-text")
        feed.items = [
            Message(id: 1, text: unchangedText, accent: false),
            Message(id: 2, text: repeated("middle-message"), accent: false),
            Message(id: 3, text: editedText, accent: false),
            Message(id: 4, text: repeated("last-message"), accent: false)
        ]
        await waitForItems(feed)

        let unchangedFrame = try XCTUnwrap(feed._debugResolvedFrame(at: 0))
        let unchangedFragments = feed._debugFragments(at: 0).map(\.frame)
        let editedFrame = try XCTUnwrap(feed._debugResolvedFrame(at: 2))
        feed.contentOffset = CGPoint(x: 0, y: editedFrame.maxY + 1)
        feed.layoutSubviews()
        XCTAssertLessThan(editedFrame.maxY, feed.contentOffset.y,
            "The item changed below is outside the viewport before the simultaneous edit and append")

        let newText = repeated("updated-offscreen-user")
        feed.items = [
            Message(id: 1, text: unchangedText, accent: false),
            Message(id: 2, text: repeated("middle-message"), accent: false),
            Message(id: 3, text: newText, accent: false, revision: 1),
            Message(id: 4, text: repeated("last-message"), accent: false),
            Message(id: 5, text: "User: follow-up question", accent: true),
            Message(id: 6, text: "Assistant: second answer", accent: false)
        ]
        feed.layoutSubviews()

        XCTAssertEqual(feed._workingRangeMissCount(from: 0, to: 1), 0,
            "The unchanged earlier answer keeps its committed layout slot")
        XCTAssertEqual(feed._workingRangeMissCount(from: 2, to: 3), 1,
            "Only the changed offscreen message's old slot is invalidated")
        await waitForItems(feed)

        XCTAssertEqual(feed._debugResolvedFrame(at: 0), unchangedFrame)
        XCTAssertEqual(feed._debugFragments(at: 0).map(\.frame), unchangedFragments)
        XCTAssertEqual(text(at: 2, in: feed), newText)
        XCTAssertEqual(feed.tables.map(\.itemID), (1...6).map { AnyHashable($0) })
        XCTAssertTrue(text(at: 4, in: feed).contains("User: follow-up question"))
        XCTAssertTrue(text(at: 5, in: feed).contains("Assistant: second answer"))
        await drainFeedWork(feed)
    }

    func testPrependRemovalAndPureReorderInvalidateAndRemapSlots() async throws {
        let feed = makeFeed()
        let initial = [
            Message(id: 10, text: "Answer ten", accent: false),
            Message(id: 20, text: "Answer twenty", accent: false),
            Message(id: 30, text: "Answer thirty", accent: false)
        ]
        feed.items = initial
        await waitForItems(feed)

        let prepended = [Message(id: 5, text: "Prepended item", accent: false)] + initial
        feed.items = prepended
        feed.layoutSubviews()
        assertNoStaleSlots(feed, expected: ["Prepended item", "Answer ten", "Answer twenty", "Answer thirty"],
            "A prepend shifts every slot and must take the full invalidation fallback")
        await waitForItems(feed)
        XCTAssertEqual(feed.tables.map(\.itemID), [5, 10, 20, 30].map { AnyHashable($0) })
        XCTAssertEqual((0..<4).map { text(at: $0, in: feed) }, ["Prepended item", "Answer ten", "Answer twenty", "Answer thirty"])

        let removed = [prepended[0], prepended[1], prepended[3]]
        feed.items = removed
        feed.layoutSubviews()
        assertNoStaleSlots(feed, expected: ["Prepended item", "Answer ten", "Answer thirty"],
            "Removal must clear old index slots before new content is committed")
        await waitForItems(feed)
        XCTAssertEqual(feed.tables.map(\.itemID), [5, 10, 30].map { AnyHashable($0) })
        XCTAssertEqual((0..<3).map { text(at: $0, in: feed) }, ["Prepended item", "Answer ten", "Answer thirty"])

        let reordered = [removed[2], removed[0], removed[1]]
        feed.items = reordered
        feed.layoutSubviews()
        assertNoStaleSlots(feed, expected: ["Answer thirty", "Prepended item", "Answer ten"],
            "A pure reorder shifts survivors even when no content changed")
        await waitForItems(feed)
        XCTAssertEqual(feed.tables.map(\.itemID), [30, 5, 10].map { AnyHashable($0) })
        XCTAssertEqual((0..<3).map { text(at: $0, in: feed) }, ["Answer thirty", "Prepended item", "Answer ten"])
        await drainFeedWork(feed)
    }

    func testWidthAndContentSizeChangesRebuildGeometryAndAppearanceUpdatesRefreshDescriptor() async throws {
        let center = NotificationCenter()
        let feed = makeFeed(width: 390, height: 700, notificationCenter: center)
        let content = repeated("Dynamic type and width changes must reflow this text block.", count: 35)
        feed.items = [Message(id: 1, text: content, accent: false)]
        await waitForItems(feed)
        let wideFrame = try XCTUnwrap(feed._debugResolvedFrame(at: 0))
        let originalText = text(at: 0, in: feed)

        feed.frame = CGRect(x: 0, y: 0, width: 240, height: 700)
        feed.layoutSubviews()
        let narrowHeight = await waitForHeightGrowth(feed, index: 0, over: wideFrame.height)
        XCTAssertNotNil(narrowHeight,
            "Changing width must invalidate old geometry and remeasure wrapped text")
        XCTAssertEqual(text(at: 0, in: feed), originalText)

        let narrowFrame = try XCTUnwrap(feed._debugResolvedFrame(at: 0))
        center.post(
            name: UIContentSizeCategory.didChangeNotification,
            object: nil,
            userInfo: [UIContentSizeCategory.newValueUserInfoKey: UIContentSizeCategory.accessibilityExtraExtraExtraLarge]
        )
        let accessibilityHeight = await waitForHeightGrowth(feed, index: 0, over: narrowFrame.height)
        XCTAssertNotNil(accessibilityHeight,
            "A content-size-category change must invalidate cached layout and remeasure text")
        XCTAssertEqual(text(at: 0, in: feed), originalText)

        let beforeAppearance = feed._debugFragments(at: 0)
        let beforeAppearanceFrame = try XCTUnwrap(feed._debugResolvedFrame(at: 0))
        feed.items = [
            Message(id: 1, text: content, accent: true, revision: 1),
            Message(id: 2, text: "Appended after an appearance change", accent: false)
        ]
        feed.layoutSubviews()
        await waitForItems(feed)
        let afterAppearance = feed._debugFragments(at: 0)
        guard case .text(let before) = try XCTUnwrap(beforeAppearance.first).content,
              case .text(let after) = try XCTUnwrap(afterAppearance.first).content else {
            return XCTFail("Appearance-change fixture must remain text")
        }
        XCTAssertEqual(before.content, after.content)
        XCTExpectFailure("VelocityUI-6c9f: appearance-only changes keep the old text descriptor and pixels") {
            XCTAssertNotEqual(before.color, after.color,
                "An appearance change combined with append must commit the new raster descriptor")
        }
        XCTAssertEqual(beforeAppearance.map(\.frame), afterAppearance.map(\.frame),
            "The fallback must preserve the unchanged geometry while refreshing appearance")
        XCTAssertEqual(feed._debugResolvedFrame(at: 0), beforeAppearanceFrame)
        XCTAssertTrue(text(at: 1, in: feed).contains("Appended after an appearance change"))
        await drainFeedWork(feed)
    }

    func testMarkdownDocumentContentChangeForSameItemIDShowsNewContent() async {
        let feed = makeFeed()
        var markdown = "Original document content"
        feed.cellBuilder = { _ in MarkdownDocument(markdown: markdown).node() }
        feed.items = [Message(id: 1, text: "document", accent: false)]
        await waitForItems(feed)

        markdown = "Replacement document content"
        feed.items = [Message(id: 1, text: "document", accent: false, revision: 1)]
        feed.layoutSubviews()
        await waitForItems(feed)

        XCTAssertTrue(text(at: 0, in: feed).contains("Replacement document content"))
        XCTAssertFalse(text(at: 0, in: feed).contains("Original document content"),
            "A same-ID content change must re-layout through the cold path, not reuse the old table")
        await drainFeedWork(feed)
    }

    func testSameIDContentChangeKeepsOldBitmapsUntilNewRasterLands() async {
        let feed = makeFeed()
        var markdown = "Original document content"
        feed.cellBuilder = { _ in MarkdownDocument(markdown: markdown).node() }
        feed.items = [Message(id: 1, text: "document", accent: false)]
        await waitForItems(feed)
        let rasterDeadline = ContinuousClock.now.advanced(by: .seconds(10))
        while feed._debugPaintedBitmaps(at: 0).isEmpty, ContinuousClock.now < rasterDeadline {
            feed.layoutSubviews()
            await feed.pipeline.waitForCurrentPrefetch()
            await Task.yield()
        }
        let oldBitmaps = feed._debugPaintedBitmaps(at: 0)
        XCTAssertFalse(oldBitmaps.isEmpty, "Precondition: the original raster must be painted")
        let cellBefore = feed._cellLayer(at: 0)

        markdown = "Replacement document content"
        feed.items = [Message(id: 1, text: "document", accent: false, revision: 1)]

        // Every observation until the new text commits must still show painted pixels.
        var blankObservations = 0
        var sawNewContent = false
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline {
            feed.layoutSubviews()
            if feed._debugPaintedBitmaps(at: 0).isEmpty { blankObservations += 1 }
            if text(at: 0, in: feed).contains("Replacement document content") { sawNewContent = true; break }
            await feed.pipeline.waitForCurrentPrefetch()
            await Task.yield()
        }
        XCTAssertTrue(sawNewContent, "The replacement content must commit")
        XCTAssertEqual(blankObservations, 0,
            "A same-ID content change must keep the old bitmaps painted until the new raster lands")
        XCTAssertTrue(cellBefore === feed._cellLayer(at: 0), "The cell must be reconfigured in place")

        let landDeadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < landDeadline {
            feed.layoutSubviews()
            await feed.pipeline.waitForCurrentPrefetch()
            let now = feed._debugPaintedBitmaps(at: 0)
            if !now.isEmpty, now.values.allSatisfy({ new in !oldBitmaps.values.contains { $0 === new } }) { break }
            await Task.yield()
        }
        let landed = feed._debugPaintedBitmaps(at: 0)
        XCTAssertFalse(landed.isEmpty, "The new raster must be painted")
        XCTAssertTrue(landed.values.allSatisfy { new in !oldBitmaps.values.contains { $0 === new } },
            "The painted bitmaps must be the new raster, not the old one")
        await drainFeedWork(feed)
    }

    func testMarkdownDocumentSpacingChangeRebuildsBlockGeometry() async throws {
        let feed = makeFeed()
        let markdown = "First paragraph\n\nSecond paragraph\n\nThird paragraph"
        var spacing: CGFloat = 8
        feed.cellBuilder = { _ in MarkdownDocument(markdown: markdown).node(spacing: spacing) }
        feed.items = [Message(id: 1, text: "document", accent: false)]
        await waitForItems(feed)
        let originalFragments = feed._debugFragments(at: 0)
        XCTAssertGreaterThanOrEqual(originalFragments.count, 3)
        let originalText = text(at: 0, in: feed)
        let originalGap = originalFragments[1].frame.minY - originalFragments[0].frame.maxY

        spacing = 28
        feed.items = [Message(id: 1, text: "document", accent: false, revision: 1)]
        feed.layoutSubviews()
        await waitForItems(feed)
        let rebuiltFragments = feed._debugFragments(at: 0)
        XCTAssertEqual(rebuiltFragments.count, originalFragments.count)
        XCTAssertEqual(text(at: 0, in: feed), originalText)
        let rebuiltGap = rebuiltFragments[1].frame.minY - rebuiltFragments[0].frame.maxY
        XCTAssertGreaterThan(rebuiltGap, originalGap + 10,
            "A spacing change must rebuild block geometry")
        await drainFeedWork(feed)
    }
}
#endif
