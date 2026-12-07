// FeedScrollView+Items.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

extension FeedScrollView {

    // MARK: - Items change

    func itemsDidChange(from oldItems: [Item]) {
        // Cleared unconditionally regardless of call site — any call fully resyncs
        // snapshot/tables to the current items, so a pending marker is always stale afterward.
        _pendingItemsDiffBase = nil
        defer { forceTableRebuild = false }
        guard let builder = cellBuilder else { return }

        let nextTables = buildNextTables(using: builder, oldItems: oldItems)
        let nextSnapshot = LayoutSnapshot(tables: nextTables)
        let changeSet = differ.diff(prev: snapshot, next: nextSnapshot)

        guard changeSet.hasChanges || changeSet.survived.contains(where: { $0.prevIdx != $0.nextIdx }) else {
            snapshot = nextSnapshot
            tables = nextTables
            return
        }

        let (oldFrames, survivors) = computeSurvivorsAndRecycleRemoved(changeSet: changeSet)
        let plan = decideInvalidation(changeSet: changeSet, survivors: survivors)

        commitSnapshot(nextSnapshot, nextTables: nextTables, oldFrames: oldFrames, survivors: survivors)

        if plan.canDeferInvalidation,
           changeSet.added.isEmpty,
           changeSet.layoutChanged.allSatisfy({ visibleCells[$0.prevIdx] == nil }),
           changeSet.survived.allSatisfy({ $0.prevIdx == $0.nextIdx }),
           changeSet.appearanceChanged.isEmpty, changeSet.mediaChanged.isEmpty {
            finishItemsChange(itemCountGrew: false, tookInPlaceFastPath: true)
            return
        }

        let tookInPlaceFastPath = reconcileVisibleCells(changeSet: changeSet, plan: plan)

        finishItemsChange(itemCountGrew: items.count > oldItems.count, tookInPlaceFastPath: tookInPlaceFastPath)
    }

    /// Builds `nextTables` from `items`, reusing a cached table when `itemSignature` reports an
    /// unchanged signature and evicting cache entries for items no longer present.
    private func buildNextTables(
        using builder: @MainActor (Item) -> any RenderNode, oldItems: [Item]
    ) -> [NodeTable] {
        var nextTables: [NodeTable] = []
        nextTables.reserveCapacity(items.count)
        if let signature = itemSignature {
            for item in items {
                let sig = signature(item)
                if let hit = tableCache[item.id], hit.sig == sig {
                    nextTables.append(hit.table)
                } else {
                    let table = flatten(builder(item), itemID: item.id, contentSizeCategory: contentSizeCategory)
                    nextTables.append(table)
                    tableCache[item.id] = (sig, table)
                }
            }
            if tableCache.count > items.count {
                let activeIDs = Set(items.lazy.map(\.id))
                let toRemove = tableCache.keys.filter { !activeIDs.contains($0) }
                for key in toRemove { tableCache.removeValue(forKey: key) }
            }
        } else {
            var previousIndexByID: [Item.ID: Int] = [:]
            previousIndexByID.reserveCapacity(oldItems.count)
            for (index, item) in oldItems.enumerated() { previousIndexByID[item.id] = index }
            for item in items {
                let previousIndex = previousIndexByID[item.id]
                let previousTable = previousIndex.flatMap { $0 < tables.count ? tables[$0] : nil }
                if !forceTableRebuild, let previousIndex, let previousTable,
                   itemEquals?(oldItems[previousIndex], item) == true {
                    nextTables.append(previousTable)
                    continue
                }
                nextTables.append(flatten(builder(item), itemID: item.id, contentSizeCategory: contentSizeCategory))
            }
        }
        return nextTables
    }

    /// Captures old frames and builds (prevIdx, nextIdx) survivors before clobbering them —
    /// covers all items with a known previous height, Int-keyed so there's zero AnyHashable
    /// boxing — then recycles cells for removed items (prevIdx is the old index in
    /// `visibleCells`). Must run before `tables`/`snapshot` are overwritten with the next
    /// generation.
    private func computeSurvivorsAndRecycleRemoved(
        changeSet: ChangeSet
    ) -> (oldFrames: [CGRect], survivors: [(prevIdx: Int, nextIdx: Int)]) {
        let oldFrames = resolvedFrames
        var survivors: [(prevIdx: Int, nextIdx: Int)] = []
        survivors.reserveCapacity(tables.count)
        for e in changeSet.survived      { survivors.append(e) }
        for e in changeSet.layoutChanged { survivors.append((prevIdx: e.prevIdx, nextIdx: e.nextIdx)) }
        for e in changeSet.appearanceChanged { survivors.append((prevIdx: e.prevIdx, nextIdx: e.nextIdx)) }
        for e in changeSet.mediaChanged  { survivors.append((prevIdx: e.prevIdx, nextIdx: e.nextIdx)) }

        for r in changeSet.removed {
            if let cell = visibleCells.removeValue(forKey: r.prevIdx) {
                returnToPool(cell)
            }
            unmountAccessibilityElement(for: r.prevIdx)
        }
        return (oldFrames, survivors)
    }

    /// Small value-type carrier passed from `decideInvalidation` to `reconcileVisibleCells` —
    /// replaces the long-lived shared locals the pre-decomposition `itemsDidChange` glued its
    /// phases together with.
    private struct DiffPlan {
        let survivors: [(prevIdx: Int, nextIdx: Int)]
        let needsFullInvalidation: Bool
        let canDeferInvalidation: Bool
        let preservesAppendSlots: Bool
    }

    /// Decides whether this change needs a full `WorkingRange` invalidation, or only a per-slot
    /// one (stable indices).
    private func decideInvalidation(
        changeSet: ChangeSet, survivors: [(prevIdx: Int, nextIdx: Int)]
    ) -> DiffPlan {
        let indicesUnchanged = survivors.allSatisfy { $0.prevIdx == $0.nextIdx }
        let preservesAppendSlots = !changeSet.added.isEmpty && changeSet.removed.isEmpty
            && changeSet.appearanceChanged.isEmpty && changeSet.mediaChanged.isEmpty
            && indicesUnchanged && changeSet.added.allSatisfy { $0.nextIdx >= tables.count }
        let needsFullInvalidation = !changeSet.layoutChanged.isEmpty ||
                                    !changeSet.removed.isEmpty ||
                                    !changeSet.added.isEmpty || !indicesUnchanged

        // Stable indices allow invalidating only the changed slots: offscreen edits individually
        // here, visible ones in `resolveDeferredInvalidation`.
        let canDeferInvalidation = needsFullInvalidation
            && changeSet.removed.isEmpty && indicesUnchanged
            && (preservesAppendSlots || (changeSet.added.isEmpty && !changeSet.layoutChanged.isEmpty))

        if needsFullInvalidation {
            for e in changeSet.layoutChanged {
                evictChangedResidentRasters(previousTable: e.prev, newTable: e.next, nextIdx: e.nextIdx)
            }

            if canDeferInvalidation {
                for e in changeSet.layoutChanged where visibleCells[e.prevIdx] == nil {
                    workingRange.invalidate(at: e.prevIdx)
                }
                // New slots need a fresh batch even if the warm range did not move.
                if preservesAppendSlots { _pendingPipelineInvalidation = true }
            } else {
                workingRange.invalidateAll()
                _pendingPipelineInvalidation = true
            }
        }

        return DiffPlan(
            survivors: survivors,
            needsFullInvalidation: needsFullInvalidation,
            canDeferInvalidation: canDeferInvalidation,
            preservesAppendSlots: preservesAppendSlots
        )
    }

    /// A same-id edit changes a block's content but not its `BlockKey` — the key is
    /// `itemID + blockID`, content-independent (see `BlockKey`). The resident tier
    /// (`visibleBlockStore`) still holds the pre-edit raster under that key. The pipeline writes
    /// the fresh raster to `frozenBitmapStore`, but `buildSyncMap` reads the resident tier first
    /// and would serve the stale one. So drop the stale resident rasters here.
    ///
    /// Evict ONLY blocks whose `contentHash` changed. An unchanged block must stay resident:
    /// on first paint `buildSyncMap` promotes it out of `frozenBitmapStore` and evicts it there,
    /// so the resident tier is its only copy — evicting it would blank the block. VelocityUI-93um.
    private func evictChangedResidentRasters(previousTable: NodeTable, newTable: NodeTable, nextIdx: Int) {
        guard nextIdx < items.count else { return }
        let itemID = items[nextIdx].id
        let width = measureWidth(for: containerWidth)
        guard let (prevBlocks, _) = flatBlocks(for: previousTable, itemID: itemID, width: width),
              let (newBlocks, _) = flatBlocks(for: newTable, itemID: itemID, width: width)
        else { return }
        var newHashByID: [BlockID: Int] = [:]
        for b in newBlocks { if let id = b.blockID { newHashByID[id] = b.contentHash } }
        var stale: Set<BlockKey> = []
        for b in prevBlocks {
            guard let id = b.blockID else { continue }
            if newHashByID[id] != b.contentHash { stale.insert(b.key) }
        }
        if !stale.isEmpty { environment.visibleBlockStore.evict(stale) }
    }

    private func commitSnapshot(
        _ nextSnapshot: LayoutSnapshot,
        nextTables: [NodeTable],
        oldFrames: [CGRect],
        survivors: [(prevIdx: Int, nextIdx: Int)]
    ) {
        snapshot = nextSnapshot
        tables = nextTables
        rebuildFrames(oldFrames: oldFrames, survivors: survivors)
    }

    /// Reconciles `visibleCells` against the new `tables`/`plan` — either the full reuse/recycle
    /// loop (when layout-impacting changes exist) or a lightweight appearance/media re-fetch.
    /// Returns whether the change settled without a pipeline re-measure (offscreen-only edits at
    /// stable indices), gating the `lastNotifiedLeadingIndex` reset in `finishItemsChange`.
    private func reconcileVisibleCells(changeSet: ChangeSet, plan: DiffPlan) -> Bool {
        guard plan.needsFullInvalidation else {
            refreshAppearanceAndMediaChanged(changeSet: changeSet)
            return false
        }
        return reuseOrRecycleVisibleCells(changeSet: changeSet, plan: plan)
    }

    private func refreshAppearanceAndMediaChanged(changeSet: ChangeSet) {
        for e in changeSet.appearanceChanged {
            guard let cell = visibleCells[e.nextIdx],
                  let wrEntry = workingRange.entry(at: e.nextIdx) else { continue }
            let freshFragments = extractFragments(table: e.next, layout: wrEntry.layout)
            cell.cancelPendingMedia()
            spawnMediaFetches(for: cell, fragments: freshFragments, itemID: e.next.itemID)
        }
        for e in changeSet.mediaChanged {
            guard let cell = visibleCells[e.nextIdx],
                  let wrEntry = workingRange.entry(at: e.nextIdx) else { continue }
            let freshFragments = extractFragments(table: e.next, layout: wrEntry.layout)
            cell.cancelPendingMedia()
            spawnMediaFetches(for: cell, fragments: freshFragments, itemID: e.next.itemID)
        }
    }

    private func reuseOrRecycleVisibleCells(changeSet: ChangeSet, plan: DiffPlan) -> Bool {
        // reuseDecision gates recycling explicitly rather than trusting that survivors always
        // match identity — makes the decision rule the one source of truth and testable.
        var survivorByPrevIdx: [Int: Int] = [:]
        survivorByPrevIdx.reserveCapacity(plan.survivors.count)
        for s in plan.survivors { survivorByPrevIdx[s.prevIdx] = s.nextIdx }

        var keptCells: [Int: RenderCell] = [:]
        keptCells.reserveCapacity(visibleCells.count)

        // frameMap/accessibilityElementsByIndex are keyed the same way as visibleCells — a
        // survivor's index shift (e.g. a prepend) must remap them too, or a stale prevIdx entry
        // would misreport an unrelated item's frame/label after the reindex.
        var keptFrameMap: [Int: CGRect] = [:]
        keptFrameMap.reserveCapacity(visibleCells.count)
        var keptAccessibilityElements: [Int: UIAccessibilityElement] = [:]
        keptAccessibilityElements.reserveCapacity(visibleCells.count)

        for (prevIdx, cell) in visibleCells {
            guard let nextIdx = reuseIndex(prevIdx: prevIdx, cell: cell, survivorByPrevIdx: survivorByPrevIdx) else {
                unmountAccessibilityElement(for: prevIdx)
                continue
            }
            keptCells[nextIdx] = cell
            if let frame = frameMap[prevIdx] { keptFrameMap[nextIdx] = frame }
            if let element = accessibilityElementsByIndex[prevIdx] { keptAccessibilityElements[nextIdx] = element }
        }
        visibleCells = keptCells
        frameMap = keptFrameMap
        accessibilityElementsByIndex = keptAccessibilityElements

        return resolveDeferredInvalidation(changeSet: changeSet, plan: plan, keptCells: keptCells)
    }

    /// Settles the deferred (per-slot) invalidation `decideInvalidation` only established
    /// eligibility for. No visible cell changed: nothing more to do. A visible layout-changed
    /// cell needs fresh geometry, so fall back to a full invalidate. Also re-enrolls every kept
    /// index into `_pendingFragmentIndices` so `refineKnownFrames` refreshes its content once
    /// WorkingRange recommits — without this, a same-id survivor freezes on stale content until
    /// it re-mounts.
    private func resolveDeferredInvalidation(
        changeSet: ChangeSet, plan: DiffPlan, keptCells: [Int: RenderCell]
    ) -> Bool {
        var settledWithoutRemeasure = false
        if plan.canDeferInvalidation {
            let hasVisibleChange = changeSet.layoutChanged.contains { keptCells[$0.nextIdx] != nil }
            if !hasVisibleChange {
                settledWithoutRemeasure = !plan.preservesAppendSlots
            } else {
                if plan.preservesAppendSlots {
                    for entry in changeSet.layoutChanged { workingRange.invalidate(at: entry.nextIdx) }
                } else {
                    workingRange.invalidateAll()
                }
                _pendingPipelineInvalidation = true
            }
        }

        _pendingFragmentIndices.removeAll(keepingCapacity: true)
        _pendingFragmentIndices.formUnion(keptCells.keys)

        return settledWithoutRemeasure
    }

    /// One visible cell's reuse decision: the survivor's next index when the cell stays bound
    /// (detached, re-attached later by `updateVisibleCells`'s mount loop), or `nil` after
    /// recycling it back to the pool.
    private func reuseIndex(prevIdx: Int, cell: RenderCell, survivorByPrevIdx: [Int: Int]) -> Int? {
        guard let nextIdx = survivorByPrevIdx[prevIdx], nextIdx < tables.count,
              reuseDecision(oldID: cell.currentItemID, newID: tables[nextIdx].itemID) == .inPlace
        else {
            cell.layer.removeFromSuperlayer()
            returnToPool(cell)
            return nil
        }
        // Detach without repositioning: survivor indices can shift relative to items still to be
        // mounted this pass (e.g. a prepend). updateVisibleCells' mount loop re-attaches in
        // ascending visible-index order to preserve z-order.
        cell.layer.removeFromSuperlayer()
        return nextIdx
    }

    /// Reset reachEnd gate if item count grew (new page arrived). On the fully-resolved fast
    /// path, WorkingRange was patched directly (not invalidated), so nothing needs a pipeline
    /// re-measure — re-notifying would just spawn a wasted Task that early-returns inside
    /// onIndexBoundary.
    private func finishItemsChange(itemCountGrew: Bool, tookInPlaceFastPath: Bool) {
        if itemCountGrew {
            reachEndFired = false
        }
        if !tookInPlaceFastPath {
            lastNotifiedLeadingIndex = -1
        }
        syncContentSize()
        setNeedsLayout()
    }

    /// Recognizes the one item shape this diff optimizes: a root `.vstack` whose direct children
    /// are all leaves — no nesting, no hstack/zstack — the "VStack of message blocks"
    /// shape a chat message produces. Returns `nil` for any other shape, so the caller falls
    /// back to the full-refresh path instead of a possibly-wrong optimization.
    ///
    /// Blocks are positioned 0-height placeholders at `width`; real height is filled in by the
    /// caller from measurement. `itemID` is the caller's real `Item.ID`, not `table.itemID`.
    private func flatBlocks<ID: Hashable & Sendable>(
        for table: NodeTable, itemID: ID, width: CGFloat
    ) -> (blocks: [Block], spacing: CGFloat)? {
        guard !table.nodes.isEmpty, case .vstack(let vstackDescriptor) = table.nodes[0] else { return nil }
        let childIndices = table.children(of: 0)
        // Every node beyond the root must be a direct child of it — if any node is NOT (i.e. a
        // grandchild from a nested container), childIndices.count is strictly less than
        // nodes.count - 1, catching nesting without walking parentIndices for every node.
        guard !childIndices.isEmpty, childIndices.count == table.nodes.count - 1 else { return nil }

        let ordinals = table.leafOrdinals()
        var blocks: [Block] = []
        blocks.reserveCapacity(childIndices.count)
        for nodeIndex in childIndices {
            guard let contract = table.blockRenderContract(
                at: nodeIndex, itemID: itemID, logicalOrdinal: ordinals[nodeIndex] ?? nodeIndex
            ) else { return nil }
            let frame = CGRect(x: 0, y: 0, width: width, height: 0)
            blocks.append(Block(contract: contract, id: nodeIndex, frame: frame))
        }
        return (blocks, vstackDescriptor.spacing)
    }

    /// Emits just the BlockKeys for the flat-vstack-of-leaves shape `flatBlocks` recognizes,
    /// without building any `Block`/`Fragment`/`ResolvedLayout` — scroll-path bookkeeping needs
    /// only the keys, and a full `Block` alloc on every keep-range crossing during a fling would
    /// violate the zero-allocation scroll-path invariant. Mirrors `flatBlocks`' guards exactly.
    /// Returns `true` when it inserted the full flat key set, `false` on a non-flat shape.
    ///
    /// A code block's header/body rasters live under their own `codePartID(..., part:)` keys
    /// (see `codeBodyKey` in `applyInPlaceBlockDiff`), separate from the block's own key — those
    /// part keys must also be emitted here or `updateVisibleCells` never demotes/evicts them when
    /// the block leaves the visible range.
    @discardableResult
    func flatBlockKeys<ID: Hashable & Sendable>(
        for table: NodeTable, itemID: ID, into keys: inout Set<BlockKey>
    ) -> Bool {
        guard !table.nodes.isEmpty, case .vstack = table.nodes[0] else { return false }
        let childIndices = table.children(of: 0)
        guard !childIndices.isEmpty, childIndices.count == table.nodes.count - 1 else { return false }
        // Validate the whole shape is flat first, without touching `keys` — a nested container
        // found partway through must bail without partially mutating the caller's accumulator.
        for nodeIndex in childIndices where !table.isBlockLeaf(at: nodeIndex) { return false }
        let ordinals = table.leafOrdinals()
        for nodeIndex in childIndices {
            let ownerBlockID = table.blockID(at: nodeIndex)
            let key = canonicalBlockKey(itemID: itemID, blockID: ownerBlockID, logicalOrdinal: ordinals[nodeIndex] ?? nodeIndex)
            keys.insert(key)
            if case .codeBlock = table.nodes[nodeIndex] {
                keys.insert(BlockKey(itemID: itemID, blockID: codePartID(owner: ownerBlockID, nodeIndex: nodeIndex, part: .codeHeader)))
                keys.insert(BlockKey(itemID: itemID, blockID: codePartID(owner: ownerBlockID, nodeIndex: nodeIndex, part: .codeBody)))
            }
        }
        return true
    }
}
#endif
