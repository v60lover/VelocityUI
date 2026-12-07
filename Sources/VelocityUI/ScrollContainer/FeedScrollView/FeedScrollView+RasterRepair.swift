// FeedScrollView+RasterRepair.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

extension FeedScrollView {

    // MARK: - Raster repair

    /// Schedules an async repair for any indices `buildSyncMap` flagged this pass — see
    /// VelocityUI-8otc.6.3. No-op while a repair is already in flight, so repeated layout passes
    /// during one repair coalesce into a single raster job per index. Called from
    /// `layoutSubviews`, after `updateVisibleCells`/`notifyPipelineIfNeeded` — itself
    /// `await`-free, so it doesn't touch the zero-await scroll-path contract.
    func requestRasterRepairIfNeeded() {
        repairScheduler.startIfNeeded(
            prepare: { indices in makeRepairJob(for: indices) },
            shouldRetry: { [weak self] index in
                guard let self else { return false }
                return self.visibleCells[index] != nil && self.workingRange.entry(at: index) == nil
            },
            requestLayout: { [weak self] in self?.setNeedsLayout() }
        )
    }

    /// Captures the repair inputs synchronously, then returns the async job that repairs `indices`.
    private func makeRepairJob(for indices: Set<Int>) -> RasterRepairScheduler.Job {
        var fragmentIDsByIndex: [Int: Set<Int>] = [:]
        var tileDemandByIndex: [Int: [Int: [Int]]] = [:]
        for index in indices {
            guard let entry = workingRange.entry(at: index), index < tables.count else { continue }
            let demanded = demandedRasterFragments(entry.fragments, at: index)
            fragmentIDsByIndex[index] = Set(demanded.map(\.id))
            tileDemandByIndex[index] = missingTileDemand(demanded, table: tables[index], at: index)
        }
        let capturedTables = tables
        let capturedWidth = measureWidth(for: bounds.width)
        let capturedScale = max(1, traitCollection.displayScale)
        let pipeline = self.pipeline
        let workingRange = self.workingRange
        let observer = environment.rasterDiagnosticsObserver
        let expectedHashes = indices.reduce(into: [Int: Int]()) { result, index in
            if index < capturedTables.count { result[index] = capturedTables[index].layoutHash }
        }
        let candidateKeys: [BlockKey]?
        if let observer {
            let keys = rasterDiagnosticCandidateKeys(for: indices, tables: capturedTables)
            observer.emit(.repairStarted(indices: indices.sorted(), candidateKeys: keys))
            candidateKeys = keys
        } else {
            candidateKeys = nil
        }

        return { [weak self] in
            await pipeline.repairArtifacts(
                indices: indices,
                workingRange: workingRange,
                tables: capturedTables,
                availableWidth: capturedWidth,
                scale: capturedScale,
                fragmentIDsByIndex: fragmentIDsByIndex,
                tileDemandByIndex: tileDemandByIndex,
                isTableCurrent: { [weak self] index in
                    guard let self, index < self.tables.count else { return false }
                    return self.tables[index].layoutHash == expectedHashes[index]
                }
            )
            guard let self else { return nil }
            if let observer, let candidateKeys {
                let storedKeys = candidateKeys.filter { self.environment.bitmapCache.bitmap(for: $0) != nil }
                let storedSet = Set(storedKeys)
                observer.emit(.repairFinished(
                    indices: indices.sorted(),
                    candidateKeys: candidateKeys,
                    storedKeys: storedKeys,
                    missingKeys: candidateKeys.filter { !storedSet.contains($0) }
                ))
            }
            // The repaired bitmaps now live in BitmapCache; the next updateVisibleCells pass
            // re-runs buildSyncMap for every mounted cell and paints them.
            return Set(indices.filter { index in
                self.visibleCells[index] != nil && self.workingRange.entry(at: index) == nil
                    && expectedHashes[index] != nil && index < self.tables.count
                    && self.tables[index].layoutHash != expectedHashes[index]
            })
        }
    }

    private func rasterDiagnosticCandidateKeys(for indices: Set<Int>, tables: [NodeTable]) -> [BlockKey] {
        indices.sorted().flatMap { index -> [BlockKey] in
            guard index < tables.count, let entry = workingRange.entry(at: index) else { return [] }
            let table = tables[index]
            let ordinals = table.leafOrdinals()
            let scale = max(1, traitCollection.displayScale)
            return demandedRasterFragments(entry.fragments, at: index).compactMap { fragment in
                switch fragment.content {
                case .text(let descriptor):
                    guard case .none = descriptor.codeBlockRole else { return nil }
                    // Tall paragraphs are stored per tile, never under the block key.
                    if MediaDispatcher.tileGrid(for: fragment, scale: scale) != nil { return nil }
                case .table, .mathBlock:
                    break
                default:
                    return nil
                }
                return canonicalBlockKey(
                    boxedItemID: table.itemID,
                    fragment: fragment,
                    logicalOrdinal: ordinals[fragment.id] ?? fragment.id
                )
            }
        }
    }
}
#endif
