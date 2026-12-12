// TextActionSpanTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

/// `TextRun(action:)` spans (@mentions, #hashtags) tap like `.action` nodes: through `onNodeTap`,
/// instantly, and without touching hashes.
@MainActor
final class TextActionSpanTests: XCTestCase {
    private struct Post: Identifiable, Sendable {
        let id: Int
    }

    private static let font = VFontDescriptor(size: 17, weight: 0)
    private static let black = VColorDescriptor(red: 0, green: 0, blue: 0, alpha: 1)
    private static let blue = VColorDescriptor(red: 0, green: 0, blue: 1, alpha: 1)
    private static let url = URL(string: "https://example.com")!

    private static let pieces: [(String, ActionID?)] = [
        ("Hi ", nil), ("@anna", ActionID("user:42")), (" loves ", nil), ("#swift", ActionID("tag:swift"))
    ]
    private static var content: String { pieces.map(\.0).joined() }
    private static func runs(_ pieces: [(String, ActionID?)] = pieces) -> [TextRun] {
        pieces.map { text, action in
            TextRun(length: text.utf16.count, font: font, color: action == nil ? black : blue, action: action)
        }
    }

    private func descriptor(_ runs: [TextRun]) -> TextDescriptor {
        TextDescriptor(
            content: Self.content, font: Self.font, color: Self.black, lineLimit: nil, lineBreakMode: 0,
            runs: runs, layoutHash: 0, appearanceHash: 0
        )
    }

    // MARK: - Spans

    func testActionRunsBecomeSpansAndWinOverALink() {
        var runs = Self.runs()
        runs[1] = TextRun(length: 5, font: Self.font, color: Self.blue, linkURL: Self.url, action: ActionID("user:42"))
        runs[2] = TextRun(length: 7, font: Self.font, color: Self.black, linkURL: Self.url)
        let spans = textSpans(descriptor(runs), includeLinks: true)
        XCTAssertEqual(spans.map(\.0), [.action(ActionID("user:42")), .link(Self.url), .action(ActionID("tag:swift"))],
                       "A run with both an action and a link must resolve as the action")
        XCTAssertEqual(spans.map(\.1), [NSRange(location: 3, length: 5), NSRange(location: 8, length: 7),
                                        NSRange(location: 15, length: 6)])
        XCTAssertEqual(textSpans(descriptor(runs), includeLinks: false).map(\.0),
                       [.action(ActionID("user:42")), .action(ActionID("tag:swift"))],
                       "Action spans count even when links are off")
    }

    func testEachActionSpanResolvesAtItsOwnGlyphs() throws {
        let text = descriptor(Self.runs())
        let spans = textSpanRects(in: text, wrapWidth: 1000, includeLinks: false)
        XCTAssertEqual(spans.count, 2)
        for (target, rects) in spans {
            let rect = try XCTUnwrap(rects.first)
            XCTAssertEqual(textSpanHit(in: text, wrapWidth: 1000, at: CGPoint(x: rect.midX, y: rect.midY),
                                       includeLinks: false)?.target, target)
        }
        let mention = try XCTUnwrap(spans.first?.1.first)
        XCTAssertNil(textSpanHit(in: text, wrapWidth: 1000, at: CGPoint(x: 2, y: mention.midY), includeLinks: false),
                     "The plain 'Hi' before the mention must not resolve")
    }

    func testChangingOnlyTheActionIdLeavesBothHashesAlone() {
        let a = TextNode(Self.content, runs: Self.runs())
        let b = TextNode(Self.content, runs: Self.runs([
            ("Hi ", nil), ("@anna", ActionID("user:7")), (" loves ", nil), ("#swift", ActionID("tag:ios"))
        ]))
        XCTAssertEqual(a.layoutHash, b.layoutHash, "The id must not cause a relayout")
        XCTAssertEqual(a.appearanceHash, b.appearanceHash, "The id must not cause a repaint")
    }

    // MARK: - Feed routing

    private func settledFeed(container: Bool) async throws -> (FeedScrollView<Post>, [String: CGPoint]) {
        let feed = FeedScrollView<Post>(
            environment: RenderEnvironment(),
            frame: CGRect(x: 0, y: 0, width: 390, height: 800),
            warmWindow: .items(ahead: 10, behind: 10),
            estimatedItemHeight: 300
        )
        feed.itemEquals = { $0.id == $1.id }
        feed.cellBuilder = { _ in
            let text = TextNode(Self.content, runs: Self.runs())
            let node: any RenderNode = container ? text.action("open") : text
            return node
        }
        feed.items = (0..<3).map { Post(id: $0) }
        feed.layoutSubviews()
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline,
              !(feed.estimatedIndices.isEmpty && feed._pendingFragmentIndicesCount == 0
                && !feed._debugFragments(at: 1).isEmpty) {
            await feed.pipeline.waitForCurrentPrefetch()
            await Task.yield()
            feed.layoutSubviews()
        }
        let cell = try XCTUnwrap(feed.frameMap[1])
        let fragment = try XCTUnwrap(feed._debugFragments(at: 1).first { if case .text = $0.content { true } else { false } })
        let textPoint = CGPoint(x: cell.minX + fragment.frame.midX, y: cell.minY + fragment.frame.midY)
        let hit = try XCTUnwrap(feed.resolveTextNode(at: textPoint, in: 1))
        let wrap = textWrapWidth(hit.descriptor, columnWidth: feed.measureWidth(for: feed.containerWidth, at: 1))
        let spans = textSpanRects(in: hit.descriptor, wrapWidth: wrap, includeLinks: false)
        let origin = hit.drawRect.origin
        func point(_ rect: CGRect) -> CGPoint { CGPoint(x: origin.x + rect.midX, y: origin.y + rect.midY) }
        let mention = try XCTUnwrap(spans.first?.1.first)
        let hashtag = try XCTUnwrap(spans.last?.1.first)
        return (feed, [
            "mention": point(mention),
            "hashtag": point(hashtag),
            "plain": CGPoint(x: origin.x + 2, y: origin.y + mention.midY)
        ])
    }

    func testTapsOnSpansReachOnNodeTapAheadOfTheContainer() async throws {
        let (feed, points) = try await settledFeed(container: true)
        var taps: [(ActionID, CGRect)] = []
        feed.onNodeTap = { _, id, rect in taps.append((id, rect)) }

        for name in ["mention", "hashtag", "plain"] { feed.handleTap(at: try XCTUnwrap(points[name])) }
        XCTAssertEqual(taps.map(\.0), [ActionID("user:42"), ActionID("tag:swift"), ActionID("open")],
                       "Spans must win over the enclosing .action; plain text goes to the container")
        let mentionWindow = feed.convert(try XCTUnwrap(points["mention"]), to: nil)
        XCTAssertTrue(try XCTUnwrap(taps.first?.1).insetBy(dx: -1, dy: -1).contains(mentionWindow),
                      "The rect must be the tapped span's line in window space")
        await drainFeedWork(feed)
    }

    func testASpanNeverStartsADoubleTap() async throws {
        let (feed, points) = try await settledFeed(container: false)
        feed.onDoubleTap = { _, _ in }
        XCTAssertFalse(feed.doubleTapShouldReceive(at: try XCTUnwrap(points["mention"])),
                       "A mention must stay instant, like an .action node")
        XCTAssertTrue(feed.doubleTapShouldReceive(at: try XCTUnwrap(points["plain"])),
                      "Plain text next to it still double-taps")
        await drainFeedWork(feed)
    }
}
#endif
