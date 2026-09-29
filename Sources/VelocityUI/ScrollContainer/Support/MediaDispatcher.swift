// MediaDispatcher.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

/// Owns media fan-out for `FeedScrollView`: spawning async image-fetch tasks for fragments that
/// need one, and collecting the image/text pixels already available synchronously (cache hits)
/// so `applyLayout` can paint real content instead of a placeholder on the same pass. `@MainActor`
/// — called from both the synchronous scroll path and the cold item-diff path, never itself
/// `await`s before returning.
@MainActor
final class MediaDispatcher {
    private let imageActor: ImageActor
    let visibleBlockStore: VisibleBlockStore
    let frozenBitmapStore: FrozenBitmapStore
    let hotBlockRasterizerStore: HotBlockRasterizerStore
    private let contentDeliveryObserver: (@Sendable (RenderCell.ContentTransitionKind) -> Void)?
    private let rasterDiagnosticsObserver: RasterDiagnosticsObserver?

    init(
        imageActor: ImageActor,
        visibleBlockStore: VisibleBlockStore,
        frozenBitmapStore: FrozenBitmapStore,
        hotBlockRasterizerStore: HotBlockRasterizerStore,
        contentDeliveryObserver: (@Sendable (RenderCell.ContentTransitionKind) -> Void)?,
        rasterDiagnosticsObserver: RasterDiagnosticsObserver?
    ) {
        self.imageActor = imageActor
        self.visibleBlockStore = visibleBlockStore
        self.frozenBitmapStore = frozenBitmapStore
        self.hotBlockRasterizerStore = hotBlockRasterizerStore
        self.contentDeliveryObserver = contentDeliveryObserver
        self.rasterDiagnosticsObserver = rasterDiagnosticsObserver
    }

    /// For each image fragment with a non-nil URL, spawn a Task that fetches and decodes the
    /// image then delivers it to the cell. Called at mount time and from refineKnownFrames.
    ///
    /// Cell is captured weakly to prevent a retain cycle. itemID is captured at spawn time and
    /// threaded through applyContent, which rejects callbacks whose itemID doesn't match the
    /// cell's current one.
    ///
    /// `scale` is the caller's `max(1, traitCollection.displayScale)` — this type has no
    /// `UITraitCollection` of its own.
    ///
    /// `syncMap`: fragments already painted synchronously via `applyLayout` — must not receive a
    /// second async fetch.
    func spawnMediaFetches(
        for cell: RenderCell,
        fragments: [Fragment],
        itemID: AnyHashable,
        scale: CGFloat,
        syncMap: [Int: CGImage] = [:]
    ) {
        let imageActor = self.imageActor
        let contentDeliveryObserver = self.contentDeliveryObserver

        for fragment in fragments {
            guard case .image(let d) = fragment.content, let url = d.url else { continue }
            let fragmentID = fragment.id
            guard syncMap[fragmentID] == nil else { continue }
            let targetSize = fragment.frame.size
            let cornerRadius = d.cornerRadius

            let task = Task { [weak cell] in
                guard let img = await imageActor.image(
                    for: url,
                    targetSize: targetSize,
                    cornerRadius: cornerRadius,
                    scale: scale
                ) else { return }
                // Primary defence on the fast-scroll path: MediaHandle.cancel() marks the Task
                // cancelled before prepareForReuse rebinds the cell, but imageActor.image() may
                // still return if the semaphore was already acquired. applyContent's itemID
                // guard is the defense-in-depth backup for races after this check.
                guard !Task.isCancelled else { return }
                if let transition = cell?.applyContent(id: fragmentID, image: img, for: itemID) {
                    contentDeliveryObserver?(transition)
                }
            }
            cell.addMediaHandle(MediaHandle(task: task), for: fragmentID)
        }
    }

    /// Collects synchronously available image and text pixels for a mounted item. Text artifacts
    /// are retained in the resident tier on a cache hit so viewport reconciliation can't clear them.
    ///
    /// Scale caveat: if preload ran at a different displayScale, cachedImage returns nil and the
    /// fragment silently falls back to the async path.
    ///
    /// `missingRaster` is `true` when a raster-REQUIRED fragment (non-code-body `.text` without live
    /// hot tiles, `.table`, or `.mathBlock`) misses BOTH `VisibleBlockStore` and `FrozenBitmapStore` — a WorkingRange
    /// hit proves layout/fragment metadata survived, not that the pixels did. The caller enqueues
    /// an async repair for this signal (VelocityUI-8otc.6.3); this method itself stays a pure,
    /// synchronous lookup — no rasterization, no `await`.
    func buildSyncMap(
        for fragments: [Fragment], table: NodeTable, ordinals: [Int: Int], scale: CGFloat,
        viewport: CGRect? = nil,
        tileViewport: CGRect? = nil,
        codeTileViewport: CGRect? = nil,
        codeIdentity: CodeBodyRasterIdentity? = nil,
        isHotCode: (BlockKey) -> Bool = { _ in false }
    ) -> (map: [Int: CGImage], missingRaster: Bool) {
        var map: [Int: CGImage] = [:]
        var missingRaster = false
        let itemID = table.itemID
        for fragment in fragments {
            if let viewport, !fragment.frame.intersects(viewport) { continue }
            switch fragment.content {
            case .image(let descriptor):
                guard let url = descriptor.url else { continue }
                if let image = imageActor.cachedImage(
                    for: url,
                    targetSize: fragment.frame.size,
                    cornerRadius: descriptor.cornerRadius,
                    scale: scale
                ) {
                    map[fragment.id] = image
                }
            case .text(let descriptor):
                let key = canonicalBlockKey(boxedItemID: itemID, fragment: fragment, logicalOrdinal: ordinals[fragment.id] ?? fragment.id)
                if case .body = descriptor.codeBlockRole {
                    // A tall code body paints from tiles (or live hot chunks); a short one is not flagged.
                    if let grid = Self.tileGrid(for: fragment, scale: scale), !isHotCode(key),
                       let window = codeTileViewport ?? viewport,
                       !missingTiles(for: fragment, key: key, grid: grid, window: window, identity: codeIdentity).isEmpty {
                        missingRaster = true
                    }
                    continue
                }
                // A hot paragraph paints from its live tiles (`buildCodeBodyContentMap`), not a
                // stored bitmap -- not a miss.
                if hotBlockRasterizerStore.content(for: key) != nil { continue }
                // A tall paragraph paints from tiles (`tiledContent`), never one bitmap; it is
                // missing only when a tile its window needs is in neither tier.
                if let grid = Self.tileGrid(for: fragment, scale: scale) {
                    if let window = tileViewport ?? viewport,
                       !missingTiles(for: fragment, key: key, grid: grid, window: window).isEmpty {
                        missingRaster = true
                    }
                    continue
                }
                if let image = raster(for: key, kind: .text, expectedSize: fragment.frame.size, scale: scale) {
                    map[fragment.id] = image
                } else {
                    missingRaster = true
                }
            case .table, .mathBlock:
                // Same resident/frozen lookup shape as non-code-body `.text` above — a table or
                // math-block raster is one flat `CGImage`, not a per-line chunk list. Unlike
                // `.text`, `fragment.frame` here is only the scroll clip viewport -- the raster's
                // own size is `descriptor.naturalContentSize`, which can legitimately be wider
                // (horizontal pan) -- so no size expectation is enforced.
                let key = canonicalBlockKey(boxedItemID: itemID, fragment: fragment, logicalOrdinal: ordinals[fragment.id] ?? fragment.id)
                let kind: RasterDiagnosticFragmentKind = {
                    if case .table = fragment.content { return .table }
                    return .mathBlock
                }()
                if let image = raster(for: key, kind: kind, expectedSize: nil, scale: scale) {
                    map[fragment.id] = image
                } else {
                    missingRaster = true
                }
            case .codeBlockBackground, .codeCopyIcon, .geometry:
                continue
            }
        }
        return (map, missingRaster)
    }

    /// Text layers resize pixels into their canvas frame, so validate actual pixel geometry.
    /// Tables and math use independent clip viewports and do not impose this size constraint.
    private func raster(
        for key: BlockKey, kind: RasterDiagnosticFragmentKind, expectedSize: CGSize?, scale: CGFloat
    ) -> CGImage? {
        if let artifact = visibleBlockStore.artifact(for: key) {
            if Self.isCompatible(artifact.image, expectedSize: expectedSize, scale: scale) {
                rasterDiagnosticsObserver?.emit(.rasterHit(key: key, kind: kind, fromFrozenStore: false))
                return artifact.image
            }
        }
        let frozen = frozenBitmapStore.artifact(for: key)
        if let artifact = frozen,
           Self.isCompatible(artifact.image, expectedSize: expectedSize, scale: scale) {
            visibleBlockStore.promote(artifact, for: key, from: frozenBitmapStore)
            rasterDiagnosticsObserver?.emit(.rasterHit(key: key, kind: kind, fromFrozenStore: true))
            return artifact.image
        }
        rasterDiagnosticsObserver?.emit(.rasterMiss(
            key: key, kind: kind,
            inVisibleStore: false, inFrozenStore: frozen != nil
        ))
        return nil
    }

    private static func isCompatible(_ image: CGImage, expectedSize: CGSize?, scale: CGFloat) -> Bool {
        guard let expectedSize else { return true }
        let actual = textBitmapPointSize(image, scale: scale)
        let tolerance = 1 / max(1, scale)
        return abs(actual.width - expectedSize.width) <= tolerance
            && abs(actual.height - expectedSize.height) <= tolerance
    }
}
#endif
