// NodeTable+Block.swift

import Foundation

public extension NodeTable {
    func blockRenderContract<ID: Hashable & Sendable>(at index: Int, itemID: ID, logicalOrdinal: Int? = nil) -> BlockRenderContract? {
        guard index >= 0, index < nodes.count else { return nil }
        let key = canonicalBlockKey(itemID: itemID, blockID: blockID(at: index), logicalOrdinal: logicalOrdinal ?? index)
        switch nodes[index] {
        case .text(let d): return BlockRenderContract(key: key, geometry: .measured, presentation: .text(d), geometryHash: d.layoutHash, appearanceHash: d.appearanceHash)
        case .image(let d):
            let generation = Block.hash(d.layoutHash, d.appearanceHash)
            return BlockRenderContract(key: key, geometry: d.aspectRatio.map(BlockGeometryPolicy.aspectRatio) ?? .measured, presentation: .image(d), geometryHash: d.layoutHash, appearanceHash: d.appearanceHash, contentRequest: d.url.map { _ in BlockContentRequest(key: key, generation: generation, kind: .image(d)) })
        case .icon(let d): return BlockRenderContract(key: key, geometry: .fixed(CGSize(width: d.size, height: d.size)), presentation: .icon(d), geometryHash: d.layoutHash, appearanceHash: d.appearanceHash)
        case .spacer(let length): return BlockRenderContract(key: key, geometry: .spacer(length), presentation: .geometry, geometryHash: Block.hash(length), appearanceHash: 0)
        case .hosting(let d): return BlockRenderContract(key: key, geometry: .fixed(d.size), presentation: .geometry, geometryHash: d.layoutHash, appearanceHash: d.appearanceHash)
        case .gif(let d):
            let generation = Block.hash(d.layoutHash, d.appearanceHash)
            return BlockRenderContract(key: key, geometry: d.aspectRatio.map(BlockGeometryPolicy.aspectRatio) ?? .measured, presentation: .geometry, geometryHash: d.layoutHash, appearanceHash: d.appearanceHash, contentRequest: d.url.map { _ in BlockContentRequest(key: key, generation: generation, kind: .gif(d)) })
        case .video(let d):
            let generation = Block.hash(d.layoutHash, d.appearanceHash)
            return BlockRenderContract(key: key, geometry: d.aspectRatio.map(BlockGeometryPolicy.aspectRatio) ?? .measured, presentation: .geometry, geometryHash: d.layoutHash, appearanceHash: d.appearanceHash, contentRequest: d.url.map { _ in BlockContentRequest(key: key, generation: generation, kind: .video(d)) })
        case .live(let d): return BlockRenderContract(key: key, geometry: .fixed(d.size), presentation: .geometry, geometryHash: d.layoutHash, appearanceHash: d.appearanceHash)
        case .customLayer(let size): return BlockRenderContract(key: key, geometry: .fixed(size), presentation: .geometry, geometryHash: Block.hash(size.width, size.height), appearanceHash: 0)
        case .shelf(let d):
            return BlockRenderContract(key: key, geometry: .spacer(d.height), presentation: .geometry, geometryHash: d.layoutHash, appearanceHash: d.appearanceHash)
        case .vstack, .hstack, .zstack, .decorated, .flow: return nil
        }
    }

    /// The live node at `index` as the current table describes it; nil for any other node.
    func liveDescriptor(at index: Int) -> LiveLayerDescriptor? {
        guard index >= 0, index < nodes.count, case .live(let d) = nodes[index] else { return nil }
        return d
    }

    func isBlockLeaf(at index: Int) -> Bool {
        guard index >= 0, index < nodes.count else { return false }
        switch nodes[index] {
        case .text, .image, .icon, .spacer, .hosting, .gif, .video, .live, .customLayer, .shelf: return true
        case .vstack, .hstack, .zstack, .decorated, .flow: return false
        }
    }

    /// Ordinal of every leaf among the table's flattened nodes, in node-index order — the single
    /// source `BlockKey`'s positional fallback (used when a block has no stable `BlockID`) reads
    /// from everywhere. Never derive that fallback from a raw index into an expanded `[Fragment]`
    /// array: `extractFragments` also materializes synthetic chrome fragments alongside a leaf
    /// (text backgrounds) that are not `NodeTable` nodes, so counting them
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
