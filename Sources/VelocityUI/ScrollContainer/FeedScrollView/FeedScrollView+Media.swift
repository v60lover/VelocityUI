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
    /// caller and shared with a sibling `buildCodeBodyContentMap` call over the same table, instead
    /// of each call recomputing its own copy on the scroll path.
    ///
    /// `index` is the item index this call is mounting/refreshing — on a raster miss (WorkingRange
    /// entry valid, bitmap evicted from both stores) it's recorded into the bounded
    /// `_pendingRasterRepairIndices` set so `requestRasterRepairIfNeeded()` can schedule an async
    /// repair. Purely a Set insert — no rasterization, no `await`, on this synchronous call path.
    func buildSyncMap(for fragments: [Fragment], table: NodeTable, ordinals: [Int: Int], index: Int) -> [Int: CGImage] {
        guard resolvedFrames.indices.contains(index) else { return [:] }
        let result = mediaDispatcher.buildSyncMap(
            for: fragments,
            table: table,
            ordinals: ordinals,
            scale: max(1, traitCollection.displayScale),
            viewport: blockViewport(for: resolvedFrames[index]),
            tileViewport: tileViewport(for: resolvedFrames[index]),
            codeTileViewport: codeTileViewport(for: resolvedFrames[index]),
            codeIdentity: CodeBodyRasterIdentity(
                themeGeneration: environment.highlightRegistry.themeSnapshot.generation,
                scale: max(1, traitCollection.displayScale)
            ),
            isHotCode: { [hot = environment.hotCodeStreamStore] in hot.content(for: $0) != nil }
        )
        if result.missingRaster {
            _pendingRasterRepairIndices.insert(index)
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

    /// Code-body tile demand: the visible bounds plus a small lead. Code canvases are wide, so
    /// each tile costs more than a paragraph tile; keep fewer of them resident.
    func codeTileViewport(for cellFrame: CGRect) -> CGRect {
        let lead: CGFloat = 160
        return CGRect(
            x: 0, y: contentOffset.y - cellFrame.minY - lead,
            width: cellFrame.width, height: bounds.height + 2 * lead
        )
    }

    /// Missing tile indices per tall-paragraph fragment id, for the repair batch of item `index`.
    func missingTileDemand(_ fragments: [Fragment], table: NodeTable, at index: Int) -> [Int: [Int]] {
        guard resolvedFrames.indices.contains(index) else { return [:] }
        let paragraphWindow = tileViewport(for: resolvedFrames[index])
        let codeWindow = codeTileViewport(for: resolvedFrames[index])
        let scale = max(1, traitCollection.displayScale)
        let ordinals = table.leafOrdinals()
        var demand: [Int: [Int]] = [:]
        for fragment in fragments {
            guard let grid = MediaDispatcher.tileGrid(for: fragment, scale: scale) else { continue }
            let key = canonicalBlockKey(boxedItemID: table.itemID, fragment: fragment, logicalOrdinal: ordinals[fragment.id] ?? fragment.id)
            demand[fragment.id] = mediaDispatcher.missingTiles(
                for: fragment, key: key, grid: grid,
                window: MediaDispatcher.isCodeBody(fragment) ? codeWindow : paragraphWindow, identity: codeTileIdentity(for: fragment, scale: scale)
            )
        }
        return demand
    }

    /// Theme/scale identity code-body tiles must match; `nil` for a paragraph fragment.
    func codeTileIdentity(for fragment: Fragment, scale: CGFloat) -> CodeBodyRasterIdentity? {
        guard MediaDispatcher.isCodeBody(fragment) else { return nil }
        return CodeBodyRasterIdentity(themeGeneration: environment.highlightRegistry.themeSnapshot.generation, scale: scale)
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
            case .table:
                kind = .table
            case .mathBlock:
                kind = .mathBlock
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

    /// `index` (the item index being mounted) scopes a tall paragraph's tiles to the viewport;
    /// without it only tiles already resident are shown.
    func buildCodeBodyContentMap(
        for fragments: [Fragment], table: NodeTable, ordinals: [Int: Int], index: Int? = nil
    ) -> [Int: CodeBodyLayerContent] {
        var map: [Int: CodeBodyLayerContent] = [:]
        let itemID = table.itemID
        let scale = max(1, traitCollection.displayScale)
        for fragment in fragments {
            guard case .text(let descriptor) = fragment.content else { continue }
            let key = canonicalBlockKey(boxedItemID: itemID, fragment: fragment, logicalOrdinal: ordinals[fragment.id] ?? fragment.id)
            guard case .body = descriptor.codeBlockRole else {
                // A hot paragraph's live tiles -- `MediaDispatcher.buildSyncMap` skips this key.
                if let tiles = environment.hotBlockRasterizerStore.content(for: key) {
                    map[fragment.id] = tiles
                } else if let grid = MediaDispatcher.tileGrid(for: fragment, scale: scale) {
                    let window = index.flatMap { resolvedFrames.indices.contains($0) ? tileViewport(for: resolvedFrames[$0]) : nil }
                    map[fragment.id] = mediaDispatcher.tiledContent(
                        key: key, grid: grid, canvasWidth: fragment.frame.width,
                        window: window.map { (fragment, $0) }
                    )
                }
                continue
            }
            if let content = environment.hotCodeStreamStore.content(for: key) {
                map[fragment.id] = content
                continue
            }
            if let grid = MediaDispatcher.tileGrid(for: fragment, scale: scale) {
                let window = index.flatMap { resolvedFrames.indices.contains($0) ? codeTileViewport(for: resolvedFrames[$0]) : nil }
                map[fragment.id] = mediaDispatcher.tiledContent(
                    key: key, grid: grid,
                    canvasWidth: mediaDispatcher.knownTileWidth(of: key, scale: scale) ?? fragment.frame.width,
                    window: window.map { (fragment, $0) },
                    identity: codeTileIdentity(for: fragment, scale: scale)
                )
                continue
            }
            if environment.visibleBlockStore.bitmap(for: key) == nil {
                environment.visibleBlockStore.promote([key], from: environment.frozenBitmapStore)
            }
            guard let image = environment.visibleBlockStore.bitmap(for: key) else { continue }
            let size = environment.visibleBlockStore.size(for: key) ?? fragment.frame.size
            map[fragment.id] = CodeBodyLayerContent(
                chunks: [CodeBodyChunk(image: image, size: size)], tailImage: nil, tailSize: .zero
            )
        }
        return map
    }
}
#endif
