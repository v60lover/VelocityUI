// ShelfController+Repair.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

extension ShelfController {
    /// Starts the coalesced inner repair when misses are pending. Callers check
    /// `slot.repair.pendingIndices` first, so the steady-state scroll path builds no closures.
    func requestRepairIfNeeded() {
        guard slot.repair.task == nil else { return }
        slot.repair.startIfNeeded(
            prepare: { indices in makeRepairJob(for: indices) },
            shouldRetry: { [weak self] index in
                guard let self else { return false }
                return self.visibleCells[index] != nil && self.slot.workingRange.entry(at: index) == nil
            },
            requestLayout: { [weak self] in self?.refresh() }
        )
    }

    /// Captures the repair inputs synchronously, then returns the async job for `indices`.
    private func makeRepairJob(for indices: Set<Int>) -> RasterRepairScheduler.Job {
        let capturedTables = tables
        let width = measureWidth
        let scale = displayScale
        let pipeline = slot.pipeline
        let ring = slot.workingRange
        let expectedHashes = indices.reduce(into: [Int: Int]()) { result, index in
            if index < capturedTables.count { result[index] = capturedTables[index].layoutHash }
        }
        return { [weak self] in
            await pipeline.repairArtifacts(
                indices: indices, workingRange: ring, tables: capturedTables,
                availableWidth: width, scale: scale, fragmentIDsByIndex: nil,
                isTableCurrent: { [weak self] index in
                    guard let self, index < self.tables.count else { return false }
                    return self.tables[index].layoutHash == expectedHashes[index]
                })
            guard let self else { return nil }
            return Set(indices.filter { index in
                self.visibleCells[index] != nil && ring.entry(at: index) == nil
                    && expectedHashes[index] != nil && index < self.tables.count
                    && self.tables[index].layoutHash != expectedHashes[index]
            })
        }
    }
}
#endif
