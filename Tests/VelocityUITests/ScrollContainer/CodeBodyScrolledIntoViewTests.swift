#if canImport(UIKit)
import XCTest
import UIKit
@testable import VelocityUI

/// Regression for the "scroll down to a code block, see only its background + header, no
/// code" bug. A single tall message (one always-mounted cell) holds a code block below the fold,
/// so the body is never mounted until the user scrolls to it. Scrolling to it goes through the
/// *kept-cell* branch of `updateVisibleCells` (FeedScrollView+Scroll.swift), which calls
/// `updateBlockViewport(viewportInCell:synchronousContent:)` -- the overload that defaults
/// `codeBodyContent` to `[:]`. So the body fragment would mount with an empty chunk list and
/// paint nothing, while the background (drawn inline) and header (a normal text bitmap) appear.
@MainActor
final class CodeBodyScrolledIntoViewTests: XCTestCase {
    private struct Message: Identifiable, Sendable {
        let id: Int
        var text: String
    }

    private func makeFeed(theme: MarkdownTheme) -> FeedScrollView<Message> {
        let feed = FeedScrollView<Message>(
            environment: RenderEnvironment(), frame: CGRect(x: 0, y: 0, width: 390, height: 844)
        )
        feed.cellBuilder = { message in
            MarkdownDocument(markdown: message.text, theme: theme).node()
        }
        return feed
    }

    /// The `.body`-role code fragment for item 0, or nil if not laid out yet.
    private func bodyFragment(in feed: FeedScrollView<Message>) -> Fragment? {
        feed._debugExtractFragmentsFromWorkingRange(at: 0)?.first { fragment in
            guard case .text(let descriptor) = fragment.content else { return false }
            if case .body = descriptor.codeBlockRole { return true }
            return false
        }
    }

    func testCodeBodyPaintsWhenScrolledIntoViewInsideAnAlreadyMountedCell() async throws {
        var theme = MarkdownTheme.default
        theme.code = VFontDescriptor(size: 13, weight: VFontDescriptor.regularWeight)
        let feed = makeFeed(theme: theme)

        // Enough prose to push the code block clear of the working range (viewport plus its
        // ~one-screen prefetch band below the fold), so it is never mounted until scrolled to.
        var markdown = (0..<40).map { "This is prose paragraph number \($0) explaining why rendering must never jank.\n\n" }.joined()
        markdown += "```swift\n"
        markdown += (0..<12).map { "let value\($0) = compute(\($0)) + offset // line \($0)\n" }.joined()
        markdown += "```\n\nAnd this paragraph comes after the code block.\n\n"

        feed.items = [Message(id: 0, text: markdown)]
        feed.contentOffset.y = 0
        feed.layoutSubviews()

        // Let async layout/raster delivery settle while still at the top.
        for _ in 0..<20 {
            feed.contentOffset.y = 0
            feed.layoutSubviews()
            try? await Task.sleep(for: .milliseconds(20))
        }

        // The code body must exist in layout and must have been offscreen (below the fold) the
        // whole time -- otherwise the test isn't exercising the scroll-into-view path.
        let body = try XCTUnwrap(bodyFragment(in: feed), "Expected a .body code fragment in the laid-out item")
        XCTAssertGreaterThan(body.frame.minY, feed.bounds.height,
                             "Precondition: code body must start below the fold so it was never mounted")
        XCTAssertFalse(feed._debugPaintedBitmaps(at: 0).keys.contains(body.id),
                       "Precondition: code body must not be painted while it is still offscreen at the top")

        // Now scroll down so the code body enters the viewport of the already-mounted cell.
        let maxOffset = max(0, feed.contentSize.height - feed.bounds.height)
        feed.contentOffset.y = min(maxOffset, max(0, body.frame.minY - 200))
        feed.layoutSubviews()

        // The card's chrome parts still paint...
        let nodeIndex = body.id
        let painted = feed._debugPaintedBitmaps(at: 0)
        XCTAssertNotNil(painted[codeBackgroundFragmentID(nodeIndex: nodeIndex)],
                        "Background should paint (drawn inline at mount)")
        XCTAssertNotNil(painted[codeHeaderFragmentID(nodeIndex: nodeIndex)],
                        "Header should paint (normal text bitmap)")

        // ...but the BODY must paint too. With the bug, this is the missing piece: the kept-cell
        // scroll branch never supplies codeBodyContent, so the body mounts with an empty chunk
        // list and this assertion fails.
        XCTAssertNotNil(painted[body.id],
                        "Code body must paint after scrolling it into view inside an already-mounted cell")
    }
}
#endif
