// MarkdownDocument.swift

import CoreGraphics

#if canImport(os) && DEBUG
import os
/// Compares the raw markdown image line against the URL the parser extracted from it.
private let markdownImageLog = Logger(subsystem: "com.velocityui", category: "MarkdownImage")
#endif

/// A complete markdown string parsed and styled once into DSL nodes. The whole text arrives
/// up front; to show new content, build a new document and return it from the item builder.
///
///     let doc = MarkdownDocument(markdown: message.text, theme: theme)
///     return doc.node()            // one VStackNode with a node per block
///     // or: VStackNode { doc.renderNodes }
///
/// Pass the same `MarkdownTheme` to the measurement path so styled font and layout agree.
public struct MarkdownDocument: Sendable {
    public let markdown: String
    public let theme: MarkdownTheme
    /// One node per block, in document order: `CodeBlockNode` for fences, `MarkdownTableNode`
    /// for tables, `MathBlockNode` for `$$` blocks, `AsyncImageNode` for image lines, else `TextNode`.
    public let renderNodes: [any RenderNode]

    public init(markdown: String, theme: MarkdownTheme = .default) {
        self.markdown = markdown
        self.theme = theme
        var parser = IncrementalMarkdownParser()
        parser.append(markdown)
        self.renderNodes = parser.documentNodes(theme: theme)
    }

    /// The document as a single leaf-only `VStackNode`, the shape `FeedScrollView` lays out per block.
    public func node(alignment: VHorizontalAlignment = .leading, spacing: CGFloat = 8) -> VStackNode {
        VStackNode(alignment: alignment, spacing: spacing) { renderNodes }
    }
}

extension IncrementalMarkdownParser {

    /// One parsed block with its stable identity.
    struct RenderableBlock {
        var blockID: BlockID
        var parsed: ParsedMDBlock
    }

    /// All blocks, sealed then trailing, in document order.
    var renderableBlocks: [RenderableBlock] {
        zip(sealedBlocks + hotBlocksState, sealedBlockIDs + hotBlockIDs).map {
            RenderableBlock(blockID: $0.1, parsed: $0.0)
        }
    }

    /// Every block is final in a one-shot document: sealed lifecycle, no pending-table-header
    /// placeholder.
    func documentNodes(theme: MarkdownTheme) -> [any RenderNode] {
        renderableBlocks.map { Self.renderNode(for: $0, theme: theme) }
    }

    /// One block's DSL node — see `MarkdownDocument.renderNodes` for the mapping.
    static func renderNode(for block: RenderableBlock, theme: MarkdownTheme) -> any RenderNode {
        let parsed = block.parsed
        if case .image(let url) = parsed.kind {
            #if canImport(os) && DEBUG
            markdownImageLog.debug("raw line: \(parsed.text, privacy: .public) -> parsed url: \(url.absoluteString, privacy: .public)")
            #endif
            return AsyncImageNode(url: url)
        }
        let styled = Self.style(parsed, theme: theme)
        if case .codeFence(let language) = parsed.kind {
            return CodeBlockNode(
                language: language, rawCode: styled.content, font: theme.code,
                blockID: block.blockID, blockLifecycle: .sealed
            )
        }
        if case .table(let alignments) = parsed.kind {
            return MarkdownTableNode(
                tableRows: parsed.tableRows, alignments: alignments, font: theme.body,
                blockID: block.blockID, blockLifecycle: .sealed
            )
        }
        if case .mathBlock = parsed.kind {
            return MathBlockNode(
                rawTeX: styled.content, font: theme.body,
                blockID: block.blockID, blockLifecycle: .sealed
            )
        }
        let decoration = IncrementalMarkdownParser.textDecoration(for: parsed.kind)
        return TextNode(
            styled.content, font: styled.font, color: decoration.color, runs: styled.runs,
            leadingBarColor: decoration.barColor, leadingBarWidth: decoration.barWidth, leadingBarGap: decoration.barGap,
            ruleColor: decoration.ruleColor,
            blockID: block.blockID, blockLifecycle: .sealed
        )
    }
}
