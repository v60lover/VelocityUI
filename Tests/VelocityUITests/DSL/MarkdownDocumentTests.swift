// MarkdownDocumentTests.swift

import XCTest
@testable import VelocityUI

/// One-shot markdown rendering: a whole string in, DSL nodes out. Pure — no UIKit.
final class MarkdownDocumentTests: XCTestCase {

    private func parsed(_ markdown: String) -> IncrementalMarkdownParser {
        var parser = IncrementalMarkdownParser()
        parser.append(markdown)
        return parser
    }

    // MARK: - Shape

    func testRenderNodes_CountMatchesParsedBlockCount() {
        let markdown = "# Title\n\nFirst paragraph.\n\nSecond "
        let parser = parsed(markdown)

        let expectedCount = parser.sealedBlocks.count + parser.hotBlocksState.count
        XCTAssertEqual(MarkdownDocument(markdown: markdown).renderNodes.count, expectedCount)
        XCTAssertGreaterThan(expectedCount, 1, "Precondition: fixture must have produced more than one block")
    }

    func testRenderNodes_EmptyMarkdown_IsEmpty() {
        XCTAssertTrue(MarkdownDocument(markdown: "").renderNodes.isEmpty)
    }

    func testRenderNodes_EveryBlockIsFinal() {
        let doc = MarkdownDocument(markdown: "# Title\n\nParagraph\n\n```swift\nlet x = 1\n```\n\ntrailing")

        for node in doc.renderNodes {
            switch node {
            case let n as TextNode: XCTAssertEqual(n.blockLifecycle, .sealed)
            case let n as CodeBlockNode: XCTAssertEqual(n.blockLifecycle, .sealed)
            default: XCTFail("unexpected node \(type(of: node))")
            }
        }
    }

    func testRenderNodes_TrailingPipeLine_RendersLiterally() {
        let doc = MarkdownDocument(markdown: "intro\n\n| a | b |")

        guard let last = doc.renderNodes.last as? TextNode else {
            return XCTFail("trailing block must be a TextNode")
        }
        XCTAssertEqual(last.content, "| a | b |")
    }

    func testSameMarkdown_ProducesSameNodeHashes() {
        let markdown = "# Title\n\nbody **bold**\n\n- a\n- b"
        let a = MarkdownDocument(markdown: markdown).node()
        let b = MarkdownDocument(markdown: markdown).node()

        XCTAssertEqual(a.layoutHash, b.layoutHash)
        XCTAssertEqual(a.appearanceHash, b.appearanceHash)
    }

    func testChangedMarkdown_ChangesNodeHash() {
        let a = MarkdownDocument(markdown: "one").node()
        let b = MarkdownDocument(markdown: "two").node()

        XCTAssertNotEqual(a.layoutHash, b.layoutHash)
    }

    // MARK: - Parity with blockList

    func testRenderNodes_ContentMatchesBlockList_ForEveryBlockKind() {
        let markdown = "# Heading\n\n" +
            "A plain paragraph.\n\n" +
            "```swift\nlet x = 1\n```\n\n" +
            "- first item\n" +
            "- second item\n\n" +
            "> a quote\n\n" +
            "| a | b |\n|---|---|\n| 1 | 2 |\n\n"
        let nodes = MarkdownDocument(markdown: markdown).renderNodes
        let blocks = parsed(markdown).blockList(itemID: "msg", width: 300)
        XCTAssertEqual(nodes.count, blocks.count, "Precondition: same block count on both sides")
        XCTAssertGreaterThan(blocks.count, 5, "Precondition: fixture must exercise every block kind")

        var sawCodeBlock = false
        for (node, block) in zip(nodes, blocks) {
            if let codeNode = node as? CodeBlockNode {
                sawCodeBlock = true
                XCTAssertEqual(codeNode.language, "swift")
                XCTAssertEqual(codeNode.rawCode, "let x = 1")
                continue
            }
            if node is MarkdownTableNode { continue }
            guard let textNode = node as? TextNode else {
                return XCTFail("every non-code, non-table entry must be a TextNode")
            }
            guard case .text(let descriptor) = block.fragment.content else {
                return XCTFail("every blockList entry in this fixture must be a text fragment")
            }
            XCTAssertEqual(textNode.content, descriptor.content)
            XCTAssertEqual(textNode.font.size, descriptor.font.size)
            XCTAssertEqual(textNode.font.weight, descriptor.font.weight)
        }
        XCTAssertTrue(sawCodeBlock, "Precondition: fixture must include a code fence")
    }

    @MainActor
    func testRenderNodes_RunsMatchBlockList_ForInlineStyledMarkdown() {
        let markdown = "**bold** _italic_ `code` ~~strike~~ [link](https://example.com)\n\n"
        let table = flatten(MarkdownDocument(markdown: markdown).node(), itemID: "msg")
        let blocks = parsed(markdown).blockList(itemID: "msg", width: 300)

        let flattenedRuns: [[TextRun]] = table.children(of: 0).compactMap { index in
            guard case .text(let d) = table.nodes[index] else { return nil }
            return d.runs
        }
        let blockRuns: [[TextRun]] = blocks.compactMap { block in
            guard case .text(let d) = block.fragment.content else { return nil }
            return d.runs
        }

        XCTAssertEqual(flattenedRuns.count, blockRuns.count, "Precondition: same block count on both sides")
        XCTAssertFalse(flattenedRuns.allSatisfy(\.isEmpty), "Precondition: fixture must actually produce styled runs")
        XCTAssertEqual(flattenedRuns, blockRuns)
    }

    // MARK: - Flatten shape

    /// `node()` must flatten into a root `.vstack` whose direct children are all leaves — the
    /// shape `FeedScrollView.flatBlocks(for:itemID:width:)` requires.
    @MainActor
    func testNode_FlattensToFlatLeafShape() {
        let doc = MarkdownDocument(markdown: "# Title\n\nFirst paragraph.\n\nSecond ")
        let table = flatten(doc.node(alignment: .leading, spacing: 8), itemID: "msg")

        guard case .vstack = table.nodes[0] else { return XCTFail("root must be a vstack") }
        let childIndices = table.children(of: 0)
        XCTAssertEqual(childIndices.count, table.nodes.count - 1, "no nesting")
        XCTAssertEqual(childIndices.count, doc.renderNodes.count)
        for index in childIndices {
            guard case .text = table.nodes[index] else { return XCTFail("every direct child must be a .text leaf") }
        }
    }

    // MARK: - MarkdownTheme

    func testDefaultTheme_HeadingsAreBoldAndNeverSmallerThanBody() {
        let bodySize = MarkdownTheme.default.body.size
        XCTAssertEqual(bodySize, 20)
        XCTAssertEqual(MarkdownTheme.default.body.weight, VFontDescriptor.regularWeight)

        XCTAssertEqual(MarkdownTheme.default.heading(level: 1).size, 28)
        XCTAssertEqual(MarkdownTheme.default.heading(level: 2).size, 24)
        XCTAssertEqual(MarkdownTheme.default.heading(level: 3).size, 22)
        XCTAssertEqual(MarkdownTheme.default.heading(level: 4).size, 20)

        var previous = CGFloat.greatestFiniteMagnitude
        for level in 1...6 {
            let font = MarkdownTheme.default.heading(level: level)
            XCTAssertEqual(font.weight, VFontDescriptor.boldWeight, "h\(level) must be bold")
            XCTAssertGreaterThanOrEqual(font.size, bodySize, "h\(level) must not be smaller than body")
            XCTAssertLessThanOrEqual(font.size, previous, "heading sizes must not grow as level deepens")
            previous = font.size
        }
    }

    func testTheme_UnmappedHeadingLevel_UsesFallback() {
        var theme = MarkdownTheme.default
        theme.headings[2] = nil
        XCTAssertEqual(theme.heading(level: 2), theme.headingFallback)
    }

    func testCustomTheme_RetunesHeadingFont() {
        var theme = MarkdownTheme.default
        theme.headings[2] = VFontDescriptor(size: 21, weight: VFontDescriptor.regularWeight)

        let doc = MarkdownDocument(markdown: "## Retuned heading\n\n", theme: theme)
        guard let heading = doc.renderNodes.first as? TextNode else {
            return XCTFail("first block must be the heading TextNode")
        }
        XCTAssertEqual(heading.font.size, 21)
        XCTAssertEqual(heading.font.weight, VFontDescriptor.regularWeight)
    }

    func testThemedDocumentAndBlockList_AgreeOnFont() {
        var theme = MarkdownTheme.default
        theme.headings[2] = VFontDescriptor(size: 21, weight: VFontDescriptor.boldWeight)
        let markdown = "## Heading\n\nBody paragraph.\n\n"

        let nodes = MarkdownDocument(markdown: markdown, theme: theme).renderNodes
        let blocks = parsed(markdown).blockList(itemID: "msg", width: 300, theme: theme)
        XCTAssertEqual(nodes.count, blocks.count)

        for (node, block) in zip(nodes, blocks) {
            guard let textNode = node as? TextNode,
                  case .text(let descriptor) = block.fragment.content else {
                return XCTFail("every entry must be a text node/fragment")
            }
            XCTAssertEqual(textNode.font.size, descriptor.font.size)
            XCTAssertEqual(textNode.font.weight, descriptor.font.weight)
        }
    }
}
