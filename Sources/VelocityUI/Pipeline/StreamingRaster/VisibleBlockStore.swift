import CoreGraphics
import Foundation
import os

/// Per-feed resident storage for blocks currently mounted by `FeedScrollView`.
///
/// Unlike `FrozenBitmapStore`, this store never applies LRU eviction: a visible bitmap may
/// temporarily exceed `targetByteBudget` rather than being dropped and rasterized again on the
/// next streaming token. Leaving blocks are demoted to the evictable frozen cache.
public final class VisibleBlockStore: Sendable {
    struct Entry: @unchecked Sendable {
        let bitmap: CGImage
        let size: CGSize
        let cost: Int
        let codeBodyIdentity: CodeBodyRasterIdentity?
    }

    struct State {
        var entries: [BlockKey: Entry] = [:]
        /// Tile indices held per block; see `FrozenBitmapStore.State.tilesByBlock`.
        var tilesByBlock: [BlockKey: Set<Int>] = [:]
        var currentByteTotal = 0
    }

    let state = OSAllocatedUnfairLock(initialState: State())

    /// A tuning signal for diagnostics, not a hard cap. Visible content is allowed to exceed it.
    public let targetByteBudget: Int

    public init(targetByteBudget: Int = 16 * 1024 * 1024) {
        self.targetByteBudget = max(0, targetByteBudget)
    }

    public var currentByteTotal: Int { state.withLock { $0.currentByteTotal } }

    public func bitmap(for key: BlockKey) -> CGImage? { state.withLock { $0.entries[key]?.bitmap } }

    public func size(for key: BlockKey) -> CGSize? { state.withLock { $0.entries[key]?.size } }

    /// Reads pixels and their metadata together; later replacements cannot change this snapshot.
    func artifact(for key: BlockKey) -> StoredBitmapArtifact? {
        state.withLock { st in
            guard let entry = st.entries[key] else { return nil }
            return StoredBitmapArtifact(
                image: entry.bitmap, size: entry.size, cost: entry.cost,
                codeBodyIdentity: entry.codeBodyIdentity
            )
        }
    }

    func codeBodyRaster(
        for key: BlockKey,
        identity: CodeBodyRasterIdentity
    ) -> (image: CGImage, size: CGSize)? {
        state.withLock { st in
            guard let entry = st.entries[key], entry.codeBodyIdentity == identity else { return nil }
            return (entry.bitmap, entry.size)
        }
    }

    /// Retains an active artifact. Cost comes from the real bitmap layout, including row padding.
    public func store(_ bitmap: CGImage, size: CGSize, for key: BlockKey) {
        store(bitmap, size: size, for: key, codeBodyIdentity: nil)
    }

    func store(
        _ bitmap: CGImage,
        size: CGSize,
        for key: BlockKey,
        codeBodyIdentity: CodeBodyRasterIdentity?
    ) {
        let entry = Entry(
            bitmap: bitmap,
            size: size,
            cost: Self.cost(of: bitmap),
            codeBodyIdentity: codeBodyIdentity
        )
        state.withLock { st in
            if let old = st.entries.updateValue(entry, forKey: key) {
                st.currentByteTotal -= old.cost
            }
            if let tile = key.tileIndex { st.tilesByBlock[key.wholeBlock, default: []].insert(tile) }
            st.currentByteTotal += entry.cost
        }
    }

    /// Promotes cached artifacts when their blocks enter the mounted range, then removes their
    /// cache copies so only the resident tier owns them.
    public func promote(_ keys: Set<BlockKey>, from cache: FrozenBitmapStore) {
        guard !keys.isEmpty else { return }
        var promoted: Set<BlockKey> = []
        for key in keys {
            guard let artifact = cache.artifact(for: key) else { continue }
            store(
                artifact.image,
                size: artifact.size,
                for: key,
                codeBodyIdentity: artifact.codeBodyIdentity
            )
            promoted.insert(key)
        }
        cache.evict(promoted)
    }

    /// Transfers the exact validated snapshot rather than looking up the key again.
    func promote(_ artifact: StoredBitmapArtifact, for key: BlockKey, from cache: FrozenBitmapStore) {
        store(artifact.image, size: artifact.size, for: key, codeBodyIdentity: artifact.codeBodyIdentity)
        cache.evict(artifact, for: key)
    }

    /// Demotes leaving artifacts to the ordinary LRU cache without rasterizing them again.
    public func demote(_ keys: Set<BlockKey>, to cache: FrozenBitmapStore) {
        guard !keys.isEmpty else { return }
        let entries = state.withLock { st -> [(BlockKey, Entry)] in
            keys.flatMap { key in
                Self.removeAll(&st, ofBlock: key)
            }
        }
        for (key, entry) in entries {
            cache.store(
                entry.bitmap,
                size: entry.size,
                cost: entry.cost,
                for: key,
                codeBodyIdentity: entry.codeBodyIdentity
            )
        }
    }

    public func evict(_ keys: Set<BlockKey>) {
        guard !keys.isEmpty else { return }
        state.withLock { st in
            for key in keys { _ = Self.removeAll(&st, ofBlock: key) }
        }
    }

    /// Removes `key`'s own entry and every tile entry of that block; returns what was removed.
    private static func removeAll(_ st: inout State, ofBlock key: BlockKey) -> [(BlockKey, Entry)] {
        var removed: [(BlockKey, Entry)] = []
        var all = [key]
        all += (st.tilesByBlock.removeValue(forKey: key) ?? []).map { key.tile($0) }
        for candidate in all {
            guard let entry = st.entries.removeValue(forKey: candidate) else { continue }
            st.currentByteTotal -= entry.cost
            removed.append((candidate, entry))
        }
        return removed
    }

    private static func cost(of bitmap: CGImage) -> Int {
        bitmap.bytesPerRow * bitmap.height
    }
}
