// NodeTable+Block.swift

import Foundation

public extension NodeTable {
    func blockRenderContract<ID: Hashable & Sendable>(at index: Int, itemID: ID, logicalOrdinal: Int? = nil) -> BlockRenderContract? {
        guard index >= 0, index < nodes.count else { return nil }
        let key = canonicalBlockKey(itemID: itemID, blockID: blockID(at: index), logicalOrdinal: logicalOrdinal ?? index)
        switch nodes[index] {
        case .text(let d): return BlockRenderContract(key: key, geometry: .measured, presentation: .text(d), geometryHash: d.layoutHash, appearanceHash: d.appearanceHash)
        case .codeBlock(let d): return BlockRenderContract(key: key, geometry: .measured, presentation: .text(d.bodyText), geometryHash: d.layoutHash, appearanceHash: d.appearanceHash)
        case .image(let d):
            let generation = Block.hash(d.layoutHash, d.appearanceHash)
            return BlockRenderContract(key: key, geometry: d.aspectRatio.map(BlockGeometryPolicy.aspectRatio) ?? .measured, presentation: .image(d), geometryHash: d.layoutHash, appearanceHash: d.appearanceHash, contentRequest: d.url.map { _ in BlockContentRequest(key: key, generation: generation, kind: .image(d)) })
        case .spacer(let length): return BlockRenderContract(key: key, geometry: .spacer(length), presentation: .geometry, geometryHash: Block.hash(length), appearanceHash: 0)
        case .hosting(let d): return BlockRenderContract(key: key, geometry: .fixed(d.size), presentation: .geometry, geometryHash: d.layoutHash, appearanceHash: d.appearanceHash)
        case .gif(let d):
            let generation = Block.hash(d.layoutHash, d.appearanceHash)
            return BlockRenderContract(key: key, geometry: d.aspectRatio.map(BlockGeometryPolicy.aspectRatio) ?? .measured, presentation: .geometry, geometryHash: d.layoutHash, appearanceHash: d.appearanceHash, contentRequest: d.url.map { _ in BlockContentRequest(key: key, generation: generation, kind: .gif(d)) })
        case .video(let d):
            let generation = Block.hash(d.layoutHash, d.appearanceHash)
            return BlockRenderContract(key: key, geometry: d.aspectRatio.map(BlockGeometryPolicy.aspectRatio) ?? .measured, presentation: .geometry, geometryHash: d.layoutHash, appearanceHash: d.appearanceHash, contentRequest: d.url.map { _ in BlockContentRequest(key: key, generation: generation, kind: .video(d)) })
        case .customLayer(let size): return BlockRenderContract(key: key, geometry: .fixed(size), presentation: .geometry, geometryHash: Block.hash(size.width, size.height), appearanceHash: 0)
        // `naturalContentSize` is unknown at contract time (no measurement has run yet) --
        // this synthesized Block's fragment is only ever consulted for diffing (contentHash,
        // key), never painted directly. The real paint fragment always comes from
        // `extractFragments`, which fills in the real solved size.
        case .table(let d):
            return BlockRenderContract(
                key: key, geometry: .measured,
                presentation: .table(TableRasterDescriptor(naturalContentSize: .zero, layoutHash: d.layoutHash, appearanceHash: d.appearanceHash)),
                geometryHash: d.layoutHash, appearanceHash: d.appearanceHash
            )
        // `naturalContentSize` is unknown at contract time (same reasoning as `.table` above) --
        // this synthesized Block's fragment is only ever consulted for diffing, never painted
        // directly; the real paint fragment comes from `extractFragments`.
        case .mathBlock(let d):
            return BlockRenderContract(
                key: key, geometry: .measured,
                presentation: .mathBlock(MathBlockRasterDescriptor(naturalContentSize: .zero, layoutHash: d.layoutHash, appearanceHash: d.appearanceHash)),
                geometryHash: d.layoutHash, appearanceHash: d.appearanceHash
            )
        case .shelf(let d):
            return BlockRenderContract(key: key, geometry: .spacer(d.height), presentation: .geometry, geometryHash: d.layoutHash, appearanceHash: d.appearanceHash)
        case .vstack, .hstack, .zstack: return nil
        }
    }

    func isBlockLeaf(at index: Int) -> Bool {
        guard index >= 0, index < nodes.count else { return false }
        switch nodes[index] {
        case .text, .codeBlock, .image, .spacer, .hosting, .gif, .video, .customLayer, .table, .mathBlock, .shelf: return true
        case .vstack, .hstack, .zstack: return false
        }
    }

    /// Ordinal of every leaf among the table's flattened nodes, in node-index order — the single
    /// source `BlockKey`'s positional fallback (used when a block has no stable `BlockID`) reads
    /// from everywhere. Never derive that fallback from a raw index into an expanded `[Fragment]`
    /// array: `extractFragments` also materializes synthetic chrome fragments alongside a leaf
    /// (code/text backgrounds, code headers) that are not `NodeTable` nodes, so counting them
    /// shifts the index and makes the write and read sides disagree on identity for the same
    /// block. See `canonicalBlockKey`.
    internal func leafOrdinals() -> [Int: Int] {
        var result: [Int: Int] = [:]
        result.reserveCapacity(nodes.count)
        var ordinal = 0
        for i in nodes.indices where isBlockLeaf(at: i) {
            result[i] = ordinal
            ordinal += 1
        }
        return result
    }
}

/// Stable invalidation fingerprint for one code-card paint part.
func codeBlockRenderPartHash(_ descriptor: CodeBlockDescriptor, part: RenderPartKind) -> Int {
    var hasher = Hasher()
    hasher.combine(part)
    switch part {
    case .codeBackground:
        hasher.combine(descriptor.chrome.cornerRadius)
        hasher.combine(descriptor.chrome.backgroundColor)
    case .codeHeader:
        hasher.combine(descriptor.language)
        hasher.combine(descriptor.headerFont)
    case .codeBody:
        hasher.combine(descriptor.rawCode)
        hasher.combine(descriptor.font)
        hasher.combine(descriptor.language)
    case .tableBody, .mathBody, .textBackground, .codeCopyIcon:
        // Unreachable: this function is only ever called with a `part` derived from
        // `codePartID`, which never produces `.tableBody`/`.mathBody`/`.textBackground` for a
        // `CodeBlockDescriptor` — those parts belong to a table, a math block, and a plain
        // text row's `.roundedBackground(...)` respectively, none of which have one.
        // `.codeCopyIcon` never varies with the descriptor (fixed glyph), so no call site needs
        // an invalidation fingerprint for it either.
        break
    }
    return hasher.finalize()
}
