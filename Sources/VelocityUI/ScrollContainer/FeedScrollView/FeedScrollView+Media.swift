// FeedScrollView+Media.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

extension FeedScrollView {

    // MARK: - Media pipeline

    /// Forwards to the owned `mediaDispatcher` with this feed's live display scale — see
    /// `MediaDispatcher.spawnMediaFetches`.
    func spawnMediaFetches(
        for cell: RenderCell,
        fragments: [Fragment],
        itemID: AnyHashable,
        syncMap: [Int: CGImage] = [:]
    ) {
        mediaDispatcher.spawnMediaFetches(
            for: cell,
            fragments: fragments,
            itemID: itemID,
            scale: max(1, traitCollection.displayScale),
            syncMap: syncMap
        )
    }

    /// Forwards to the owned `mediaDispatcher` with this feed's live display scale — see
    /// `MediaDispatcher.buildSyncMap`. `ordinals` is `table.leafOrdinals()` — computed once by the
    /// caller and shared with a sibling `buildTiledContentMap` call over the same table, instead
    /// of each call recomputing its own copy on the scroll path.
    ///
    /// `index` is the item index this call is mounting/refreshing — on a raster miss (WorkingRange
    /// entry valid, bitmap evicted from both stores) it's recorded into the bounded
    /// repairScheduler so `requestRasterRepairIfNeeded()` can schedule an async
    /// repair. Purely a Set insert — no rasterization, no `await`, on this synchronous call path.
    func buildSyncMap(for fragments: [Fragment], table: NodeTable, ordinals: [Int: Int], index: Int) -> [Int: CGImage] {
        guard resolvedFrames.indices.contains(index) else { return [:] }
        let result = mediaDispatcher.buildSyncMap(
            for: fragments,
            table: table,
            ordinals: ordinals,
            scale: max(1, traitCollection.displayScale),
            viewport: blockViewport(for: resolvedFrames[index]),
            tileViewport: tileViewport(for: resolvedFrames[index])
        )
        if result.missingRaster {
            repairScheduler.enqueue(index)
        }
        return result.map
    }

    /// Tall-paragraph tile demand: the visible bounds plus half a screen each side, in cell
    /// coordinates. Narrower than `blockViewport` so only about two screens of tiles stay resident.
    func tileViewport(for cellFrame: CGRect) -> CGRect {
        CGRect(
            x: 0, y: contentOffset.y - cellFrame.minY - bounds.height / 2,
            width: cellFrame.width, height: bounds.height * 2
        )
    }

    /// Missing tile indices per tall-paragraph fragment id, for the repair batch of item `index`.
    func missingTileDemand(_ fragments: [Fragment], table: NodeTable, at index: Int) -> [Int: [Int]] {
        guard resolvedFrames.indices.contains(index) else { return [:] }
        let window = tileViewport(for: resolvedFrames[index])
        let scale = max(1, traitCollection.displayScale)
        let ordinals = table.leafOrdinals()
        var demand: [Int: [Int]] = [:]
        for fragment in fragments {
            guard let grid = MediaDispatcher.tileGrid(for: fragment, scale: scale) else { continue }
            let key = canonicalBlockKey(boxedItemID: table.itemID, fragment: fragment, logicalOrdinal: ordinals[fragment.id] ?? fragment.id)
            demand[fragment.id] = mediaDispatcher.missingTiles(for: fragment, key: key, grid: grid, window: window)
        }
        return demand
    }

    /// True (and a repair is queued) while a painted cell awaiting a new layout would lose
    /// visible text: some tile of the new layout inside the tile window is not drawn yet.
    func holdsOldContent(_ cell: RenderCell, until entry: CellEntry, at index: Int) -> Bool {
        guard _pendingFragmentIndices.contains(index), !cell.layerIdentityByFragmentID.isEmpty,
              index < tables.count else { return false }
        let missing = missingTileDemand(demandedRasterFragments(entry.fragments, at: index), table: tables[index], at: index)
        guard missing.values.contains(where: { !$0.isEmpty }) else { return false }
        repairScheduler.enqueue(index)
        return true
    }

    func demandedRasterFragments(_ fragments: [Fragment], at index: Int) -> [Fragment] {
        guard resolvedFrames.indices.contains(index) else { return [] }
        let viewport = blockViewport(for: resolvedFrames[index])
        return fragments.filter { $0.frame.intersects(viewport) }
    }

    func reportMissingRasterLayers(
        in cell: RenderCell,
        fragments: [Fragment],
        table: NodeTable,
        ordinals: [Int: Int]
    ) {
        guard let observer = environment.rasterDiagnosticsObserver else { return }
        for fragment in cell.missingRasterFragments(in: fragments) {
            let kind: RasterDiagnosticFragmentKind
            switch fragment.content {
            case .text:
                kind = .text
            default:
                continue
            }
            let key = canonicalBlockKey(
                boxedItemID: table.itemID,
                fragment: fragment,
                logicalOrdinal: ordinals[fragment.id] ?? fragment.id
            )
            observer.emit(.repaintMissing(key: key, kind: kind))
        }
    }

    func reportEmptyLayoutMount(index: Int, placeholderVisible: Bool) {
        environment.rasterDiagnosticsObserver?.emit(
            .emptyLayoutMount(index: index, placeholderVisible: placeholderVisible)
        )
    }

    func reportPlaceholderExposure() {
        guard let observer = environment.rasterDiagnosticsObserver else { return }
        let count = visibleCells.values.reduce(0) { $0 + ($1.isPlaceholderVisible ? 1 : 0) }
        if count > 0 { observer.emit(.placeholderExposure(visibleCellCount: count)) }
    }

    /// Tiled content for every tall paragraph in `fragments`. `index` (the item index being
    /// mounted) scopes the tiles to the viewport; without it only tiles already resident are shown.
    func buildTiledContentMap(
        for fragments: [Fragment], table: NodeTable, ordinals: [Int: Int], index: Int? = nil
    ) -> [Int: TiledLayerContent] {
        var map: [Int: TiledLayerContent] = [:]
        let itemID = table.itemID
        let scale = max(1, traitCollection.displayScale)
        let window = index.flatMap { resolvedFrames.indices.contains($0) ? tileViewport(for: resolvedFrames[$0]) : nil }
        for fragment in fragments {
            guard let grid = MediaDispatcher.tileGrid(for: fragment, scale: scale) else { continue }
            let key = canonicalBlockKey(boxedItemID: itemID, fragment: fragment, logicalOrdinal: ordinals[fragment.id] ?? fragment.id)
            map[fragment.id] = mediaDispatcher.tiledContent(
                key: key, grid: grid, canvasWidth: fragment.frame.width,
                window: window.map { (fragment, $0) }
            )
        }
        return map
    }
}
#endif
