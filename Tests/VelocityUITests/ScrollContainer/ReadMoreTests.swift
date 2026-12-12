// ReadMoreTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@testable import VelocityUI

/// "… more" cuts text to its line limit identically for measure, raster and tap; the app owns the
/// expanded state through `onNodeTap`.
@MainActor
final class ReadMoreTests: XCTestCase {
    private static let long = (1...40).map { "word\($0)" }.joined(separator: " ")
    private static let width: CGFloat = 300

    private func descriptor(_ node: TextNode) throws -> TextDescriptor {
        let table = flatten(node, itemID: "post")
        guard case .text(let d) = try XCTUnwrap(table.nodes.first) else {
            XCTFail("Expected a text node")
            throw XCTSkip()
        }
        return d
    }

    private func lineCount(_ d: TextDescriptor) -> Int {
        let layout = makeTextKitLayout(d, layoutWidth: Self.width)
        var count = 0
        layout.manager.enumerateTextLayoutFragments(from: layout.storage.documentRange.location, options: [.ensuresLayout]) {
            count += $0.textLineFragments.count
            return true
        }
        return count
    }

    // MARK: - Cut

    func testLongTextIsCutToTheLimitAndEndsWithTheToken() throws {
        let d = try descriptor(TextNode(Self.long).lineLimit(3).readMore("more", action: "expand"))
        let cut = d.applyingReadMore(wrapWidth: Self.width)
        XCTAssertTrue(cut.content.hasSuffix("\u{2026} more"), "The cut text must end with the token: \(cut.content)")
        XCTAssertTrue(Self.long.hasPrefix(String(cut.content.dropLast("\u{2026} more".count))),
                      "Everything before the token must be the original text's start")
        XCTAssertEqual(lineCount(cut), 3, "The cut text plus token must fill exactly the limit")
        XCTAssertEqual(cut.runs.last?.action, ActionID("expand"), "The token is the tappable run")
        XCTAssertNil(cut.readMore, "The result carries no token")
        XCTAssertEqual(cut.applyingReadMore(wrapWidth: Self.width).content, cut.content, "Applying again is a no-op")
    }

    func testTextThatFitsAndExpandedTextShowNoToken() throws {
        let short = try descriptor(TextNode("Just a few words").lineLimit(3).readMore("more", action: "expand"))
        XCTAssertEqual(short.applyingReadMore(wrapWidth: Self.width).content, "Just a few words")

        let expanded = try descriptor(TextNode(Self.long).lineLimit(nil).readMore("more", action: "expand"))
        XCTAssertEqual(expanded.applyingReadMore(wrapWidth: Self.width).content, Self.long,
                       "With the limit lifted the whole text shows")
    }

    func testStyledRunsSurviveTheCut() throws {
        let first = "@anna"
        let rest = " " + Self.long
        let font = VFontDescriptor(size: 17, weight: 0)
        let node = TextNode(first + rest, runs: [
            TextRun(length: first.utf16.count, font: font, color: .primary, action: ActionID("user:1")),
            TextRun(length: rest.utf16.count, font: font, color: .primary)
        ]).lineLimit(2).readMore("more", action: "expand")
        let cut = try descriptor(node).applyingReadMore(wrapWidth: Self.width)
        XCTAssertEqual(cut.runs.first?.action, ActionID("user:1"), "The mention keeps its action")
        XCTAssertEqual(cut.runs.reduce(0) { $0 + $1.length }, (cut.content as NSString).length,
                       "Runs must cover the cut text exactly")
    }

    func testMeasureMatchesTheCutLayout() throws {
        let d = try descriptor(TextNode(Self.long).lineLimit(3).readMore("more", action: "expand"))
        let measured = TextMeasurementContext().measure(d, width: Self.width)
        let threeLines = TextMeasurementContext().measure(
            try descriptor(TextNode(Self.long).lineLimit(3)), width: Self.width)
        XCTAssertEqual(measured.height, threeLines.height, accuracy: 1, "The token must not add a line")
        let token = try XCTUnwrap(textSpanRects(in: d, wrapWidth: Self.width, includeLinks: false).last)
        XCTAssertEqual(token.0, .action(ActionID("expand")))
        XCTAssertLessThanOrEqual(try XCTUnwrap(token.1.last).maxY, measured.height + 1,
                                 "The token must sit inside the measured box")
    }

    func testTheRasterDrawsTheToken() throws {
        let d = try descriptor(TextNode(Self.long).lineLimit(3).readMore("more", action: "expand"))
        let plain = try descriptor(TextNode(Self.long).lineLimit(3))
        let size = TextMeasurementContext().measure(d, width: Self.width)
        func pixels(_ desc: TextDescriptor) throws -> Data {
            let image = try XCTUnwrap(rasterizeText(desc, layoutWidth: Self.width, outputSize: size, scale: 2))
            return try XCTUnwrap(image.dataProvider?.data as Data?)
        }
        XCTAssertEqual(try pixels(d), try pixels(d.applyingReadMore(wrapWidth: Self.width)),
                       "The raster must draw the cut text with the token")
        XCTAssertNotEqual(try pixels(d), try pixels(plain), "Without the token the last line differs")
    }

    func testHashes() throws {
        let base = TextNode(Self.long).lineLimit(3)
        let a = base.readMore("more", action: "expand")
        XCTAssertNotEqual(a.layoutHash, base.layoutHash, "Adding a token changes wrapping")
        XCTAssertNotEqual(a.layoutHash, base.readMore("show all", action: "expand").layoutHash)
        XCTAssertEqual(a.layoutHash, base.readMore("more", action: "other").layoutHash, "The id is not hashed")
        XCTAssertEqual(a.appearanceHash, base.readMore("more", action: "other").appearanceHash)
    }

    // MARK: - Feed

    private struct Post: Identifiable, Sendable {
        let id: Int
        var expanded = false
    }

    func testTappingTheTokenLetsTheAppExpandThePost() async throws {
        let feed = FeedScrollView<Post>(
            environment: RenderEnvironment(),
            frame: CGRect(x: 0, y: 0, width: 390, height: 800),
            warmWindow: .items(ahead: 10, behind: 10),
            estimatedItemHeight: 300
        )
        feed.itemEquals = { $0.id == $1.id && $0.expanded == $1.expanded }
        feed.cellBuilder = { post in
            TextNode(Self.long).lineLimit(post.expanded ? nil : 2).readMore("more", action: "expand")
        }
        func settle() async {
            feed.layoutSubviews()
            let deadline = ContinuousClock.now.advanced(by: .seconds(10))
            while ContinuousClock.now < deadline,
                  !(feed.estimatedIndices.isEmpty && feed._pendingFragmentIndicesCount == 0
                    && !feed._debugFragments(at: 1).isEmpty) {
                await feed.pipeline.waitForCurrentPrefetch()
                await Task.yield()
                feed.layoutSubviews()
            }
        }
        feed.items = (0..<3).map { Post(id: $0) }
        await settle()
        let collapsed = try XCTUnwrap(feed.frameMap[1])
        let fragment = try XCTUnwrap(feed._debugFragments(at: 1).first)
        let probe = CGPoint(x: collapsed.minX + fragment.frame.midX, y: collapsed.minY + fragment.frame.midY)
        let hit = try XCTUnwrap(feed.resolveTextNode(at: probe, in: 1))
        let wrap = textWrapWidth(hit.descriptor, columnWidth: feed.measureWidth(for: feed.containerWidth, at: 1))
        let tokenRect = try XCTUnwrap(textSpanRects(in: hit.descriptor, wrapWidth: wrap, includeLinks: false).last?.1.last)
        let tap = CGPoint(x: hit.drawRect.minX + tokenRect.midX, y: hit.drawRect.minY + tokenRect.midY)

        var expandTaps: [Int] = []
        feed.onNodeTap = { post, id, _ in if id == ActionID("expand") { expandTaps.append(post.id) } }
        feed.handleTap(at: tap)
        XCTAssertEqual(expandTaps, [1], "A tap on the drawn token must reach onNodeTap")

        feed.items = (0..<3).map { Post(id: $0, expanded: $0 == 1) }
        await settle()
        let expanded = try XCTUnwrap(feed.frameMap[1])
        XCTAssertGreaterThan(expanded.height, collapsed.height + 20, "Lifting the limit must grow the cell")
        await drainFeedWork(feed)
    }
}
#endif
