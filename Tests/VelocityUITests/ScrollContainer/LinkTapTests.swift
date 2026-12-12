// LinkTapTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

private struct LinkItem: Identifiable, Sendable, Equatable {
    let id: Int
}

private struct LinkCell: RenderView {
    let item: LinkItem
    var renderBody: TextNode { TextNode("plain") }
}

/// Link spans resolve at tap time against the rasterizer's own layout, fire instantly and only
/// while a handler is set.
@MainActor
final class LinkTapTests: XCTestCase {
    private struct Post: Identifiable, Sendable {
        let id: Int
    }

    private static let url = URL(string: "https://example.com/story")!
    private static let font = VFontDescriptor(size: 17, weight: 0)
    private static let black = VColorDescriptor(red: 0, green: 0, blue: 0, alpha: 1)
    private static let blue = VColorDescriptor(red: 0, green: 0, blue: 1, alpha: 1)

    /// `prefix` plain, `link` linked to `url`, `suffix` plain.
    private static func runs(prefix: String, link: String, suffix: String) -> [TextRun] {
        [
            TextRun(length: prefix.utf16.count, font: font, color: black),
            TextRun(length: link.utf16.count, font: font, color: blue, linkURL: url),
            TextRun(length: suffix.utf16.count, font: font, color: black)
        ]
    }

    private func descriptor(prefix: String, link: String, suffix: String) -> TextDescriptor {
        TextDescriptor(
            content: prefix + link + suffix, font: Self.font, color: Self.black, lineLimit: nil,
            lineBreakMode: 0, runs: Self.runs(prefix: prefix, link: link, suffix: suffix),
            layoutHash: 0, appearanceHash: 0
        )
    }

    private func center(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    // MARK: - Geometry

    func testSingleLineLinkHasOneRectAndOnlyItResolves() throws {
        let text = descriptor(prefix: "Plain words then ", link: "the link", suffix: " and more")
        let links = textSpanRects(in: text, wrapWidth: 1000, includeLinks: true)
        XCTAssertEqual(links.count, 1)
        let rects = try XCTUnwrap(links.first?.1)
        XCTAssertEqual(rects.count, 1, "A link on one line must yield exactly one rect")
        let rect = rects[0]
        XCTAssertGreaterThan(rect.minX, 20, "The link must start after the plain prefix, not at the line start")

        XCTAssertEqual(textSpanHit(in: text, wrapWidth: 1000, at: center(rect), includeLinks: true)?.target, .link(Self.url))
        XCTAssertNil(textSpanHit(in: text, wrapWidth: 1000, at: CGPoint(x: 5, y: rect.midY), includeLinks: true),
                     "A tap on the plain prefix must not resolve the link")
    }

    func testWrappedLinkHasOneRectPerLineAndEachResolves() throws {
        let text = descriptor(
            prefix: "Start ", link: "read the whole long story on our website today", suffix: " end"
        )
        let wrapWidth: CGFloat = 140
        let rects = try XCTUnwrap(textSpanRects(in: text, wrapWidth: wrapWidth, includeLinks: true).first?.1)
        XCTAssertGreaterThanOrEqual(rects.count, 2, "A wrapped link must yield one rect per line")
        XCTAssertEqual(Set(rects.map(\.minY)).count, rects.count, "Each rect must sit on its own line")
        for rect in rects {
            XCTAssertLessThanOrEqual(rect.maxX, wrapWidth + 1, "Rects must stay inside the wrap width")
            XCTAssertEqual(textSpanHit(in: text, wrapWidth: wrapWidth, at: center(rect), includeLinks: true)?.target, .link(Self.url))
            XCTAssertEqual(textSpanHit(in: text, wrapWidth: wrapWidth, at: center(rect), includeLinks: true)?.rect, rect,
                           "The hit must report the touched line's rect")
        }
    }

    func testTextWithoutLinksResolvesNothing() {
        let text = TextDescriptor(
            content: "No links here", font: Self.font, color: Self.black, lineLimit: nil, lineBreakMode: 0,
            layoutHash: 0, appearanceHash: 0
        )
        XCTAssertTrue(textSpans(text, includeLinks: true).isEmpty)
        XCTAssertNil(textSpanHit(in: text, wrapWidth: 300, at: CGPoint(x: 10, y: 10), includeLinks: true))
    }

    // MARK: - Feed routing

    private static let prefix = "Post caption then "
    private static let linkText = "the link"

    /// `container` wraps the post in `.action("open")`.
    private func settledFeed(
        container: Bool = true
    ) async throws -> (FeedScrollView<Post>, link: CGPoint, plain: CGPoint, icon: CGPoint) {
        let feed = FeedScrollView<Post>(
            environment: RenderEnvironment(),
            frame: CGRect(x: 0, y: 0, width: 390, height: 800),
            warmWindow: .items(ahead: 10, behind: 10),
            estimatedItemHeight: 300
        )
        feed.itemEquals = { $0.id == $1.id }
        feed.cellBuilder = { _ in
            let post = VStackNode {
                TextNode(Self.prefix + Self.linkText,
                         runs: Self.runs(prefix: Self.prefix, link: Self.linkText, suffix: ""))
                IconNode(systemName: "bookmark", size: 24).action("save")
            }
            let node: any RenderNode = container ? post.action("open") : post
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
        let fragments = feed._debugFragments(at: 1)
        let textFragment = try XCTUnwrap(fragments.first { if case .text = $0.content { true } else { false } })
        let iconFragment = try XCTUnwrap(fragments.first { if case .icon = $0.content { true } else { false } })
        let textPoint = CGPoint(x: cell.minX + textFragment.frame.midX, y: cell.minY + textFragment.frame.midY)
        let hit = try XCTUnwrap(feed.resolveTextNode(at: textPoint, in: 1))
        let wrap = textWrapWidth(hit.descriptor, columnWidth: feed.measureWidth(for: feed.containerWidth, at: 1))
        let linkRect = try XCTUnwrap(textSpanRects(in: hit.descriptor, wrapWidth: wrap, includeLinks: true).first?.1.first)
        let origin = hit.drawRect.origin
        let link = CGPoint(x: origin.x + linkRect.midX, y: origin.y + linkRect.midY)
        let plain = CGPoint(x: origin.x + 4, y: origin.y + linkRect.midY)
        let icon = CGPoint(x: cell.minX + iconFragment.frame.midX, y: cell.minY + iconFragment.frame.midY)
        return (feed, link, plain, icon)
    }

    func testTapOnALinkFiresOnLinkTapInsteadOfTheContainerAction() async throws {
        let (feed, link, plain, icon) = try await settledFeed()
        var links: [(Int, URL, CGRect)] = []
        var actions: [ActionID] = []
        feed.onLinkTap = { post, url, rect in links.append((post.id, url, rect)) }
        feed.onNodeTap = { _, id, _ in actions.append(id) }

        feed.handleTap(at: link)
        XCTAssertEqual(links.map(\.0), [1], "The link tap must reach the item drawn under it")
        XCTAssertEqual(links.first?.1, Self.url)
        let rect = try XCTUnwrap(links.first?.2)
        XCTAssertTrue(rect.insetBy(dx: -1, dy: -1).contains(feed.convert(link, to: nil)),
                      "The reported rect must be the touched link line in window space")
        XCTAssertEqual(actions, [], "A link inside an .action container must win over the container")

        feed.handleTap(at: plain)
        feed.handleTap(at: icon)
        XCTAssertEqual(links.count, 1, "Plain text and icons must not resolve the link")
        XCTAssertEqual(actions, [ActionID("open"), ActionID("save")], "Plain text goes to the container, the icon to itself")
        await drainFeedWork(feed)
    }

    func testWithoutAHandlerLinkTextBehavesLikePlainText() async throws {
        let (feed, link, _, _) = try await settledFeed()
        var actions: [ActionID] = []
        feed.onNodeTap = { _, id, _ in actions.append(id) }

        feed.handleTap(at: link)
        XCTAssertEqual(actions, [ActionID("open")], "With no onLinkTap, a tap on a link must fall through")
        feed.onDoubleTap = { _, _ in }
        XCTAssertFalse(feed.doubleTapShouldReceive(at: link), "Still inside the .action container")
        await drainFeedWork(feed)
    }

    func testALiveLinkNeverStartsADoubleTap() async throws {
        let (feed, link, plain, _) = try await settledFeed(container: false)
        feed.onDoubleTap = { _, _ in }
        XCTAssertTrue(feed.doubleTapShouldReceive(at: link), "With no onLinkTap the link is plain text")

        feed.onLinkTap = { _, _, _ in }
        XCTAssertFalse(feed.doubleTapShouldReceive(at: link), "A live link must stay instant")
        XCTAssertTrue(feed.doubleTapShouldReceive(at: plain), "Plain text next to it still double-taps")
        await drainFeedWork(feed)
    }

    // MARK: - AsyncFeed

    func testAsyncFeedModifierSetsAndClearsTheHandler() {
        let env = RenderEnvironment()
        let items = [LinkItem(id: 1)]
        let plain = AsyncFeed<LinkItem, LinkCell>(items: items, environment: env) { LinkCell(item: $0) }
        var opened: [URL] = []
        let withLinks = plain.onLinkTap { _, url, _ in opened.append(url) }

        let coordinator = withLinks.makeCoordinator()
        let view = withLinks._testMakeUIView(coordinator: coordinator)
        XCTAssertNotNil(view.onLinkTap, "The modifier must make links live at mount")
        view.onLinkTap?(LinkItem(id: 1), Self.url, .zero)
        XCTAssertEqual(opened, [Self.url], "The view must route to the caller's handler")

        plain._testUpdateUIView(uiView: view, coordinator: coordinator)
        XCTAssertNil(view.onLinkTap, "Dropping the modifier must make links plain text again")

        withLinks._testUpdateUIView(uiView: view, coordinator: coordinator)
        XCTAssertNotNil(view.onLinkTap, "Adding it back must make links live again")
    }
}
#endif
