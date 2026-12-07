// MathBlockNode.swift

import Foundation

/// A block LaTeX formula (`$$...$$` / `\[...\]`): its own centered block, mirroring
/// `CodeBlockNode`/`MarkdownTableNode`.
///
/// `flatten()` preserves this as one direct math leaf. Rasterization (SwaTex) and Variant B
/// horizontal scroll on overflow run downstream of `descriptor`.
public struct MathBlockNode: RenderNode {
    public let rawTeX: String
    /// Drives both the literal-text fallback font and SwaTex's `RenderOptions.fontSize`.
    public let font: VFontDescriptor
    /// Foreground color for both the formula ink and the literal-text fallback.
    public let color: VColorDescriptor
    public let blockID: BlockID?

    public init(
        rawTeX: String,
        font: VFontDescriptor = MathBlockNode.defaultFont,
        color: VColorDescriptor = .primary,
        blockID: BlockID? = nil
    ) {
        self.rawTeX = rawTeX
        self.font = font
        self.color = color
        self.blockID = blockID
    }

    public static let defaultFont = VFontDescriptor(size: 20, weight: VFontDescriptor.regularWeight)

    /// Covers `rawTeX` and `font.size` -- SwaTex's layout depends only on the TeX source and the
    /// target font size, not weight/family/traits, the same content-and-font split
    /// `CodeBlockNode.layoutHash` uses.
    public var layoutHash: Int {
        var h = Hasher()
        h.combine(rawTeX)
        h.combine(font.size)
        return h.finalize()
    }

    public var appearanceHash: Int {
        var h = Hasher()
        h.combine(color)
        return h.finalize()
    }

    public var managesOwnBlockIdentity: Bool { true }

    var descriptor: MathBlockDescriptor {
        MathBlockDescriptor(
            rawTeX: rawTeX,
            font: font,
            color: color,
            blockID: blockID,
            layoutHash: layoutHash,
            appearanceHash: appearanceHash
        )
    }
}
