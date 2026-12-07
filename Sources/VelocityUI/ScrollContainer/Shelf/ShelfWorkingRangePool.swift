// ShelfWorkingRangePool.swift

#if canImport(UIKit)
import CoreGraphics

/// Bounded set of resident shelf slots. A shelf holds a slot only while it is inside the outer
/// prefetch window, so off-window shelves have no ring and issue no decodes. Owned by
/// `RenderEnvironment`; capacity is a small constant (viewport height / min shelf height), not
/// feed length.
@MainActor
final class ShelfWorkingRangePool {
    struct Update {
        var entered: [ShelfResidencySlot] = []
        var exited: [BlockKey] = []
        /// In the window but over capacity: stays dormant and is retried at the next boundary.
        var denied: [BlockKey] = []
    }

    let capacity: Int
    private let ringCapacity: Int
    private let makePipeline: @Sendable () -> RenderPipeline
    private var slots: [BlockKey: ShelfResidencySlot] = [:]
    private var offsets = ShelfOffsetStore()

    nonisolated init(capacity: Int, ringCapacity: Int = 60, makePipeline: @escaping @Sendable () -> RenderPipeline) {
        precondition(capacity > 0, "ShelfWorkingRangePool needs a positive capacity")
        self.capacity = capacity
        self.ringCapacity = ringCapacity
        self.makePipeline = makePipeline
    }

    var residentCount: Int { slots.count }
    var residentKeys: Set<BlockKey> { Set(slots.keys) }
    func slot(for key: BlockKey) -> ShelfResidencySlot? { slots[key] }
    func savedOffsetX(for key: BlockKey) -> CGFloat { offsets.offset(for: key) }

    /// Records the offset of a shelf that lost its surface but keeps its slot; `savedOffsetX` then
    /// returns it on re-acquire (`slot.restoredOffsetX` is fixed at slot creation).
    func recordOffset(_ x: CGFloat, for key: BlockKey) { offsets.save(x, for: key) }

    /// Idempotent for a resident key. `nil` when the pool is full.
    func acquire(for key: BlockKey) -> ShelfResidencySlot? {
        if let existing = slots[key] { return existing }
        guard slots.count < capacity else { return nil }
        let slot = ShelfResidencySlot(
            key: key, workingRange: WorkingRange(capacity: ringCapacity),
            pipeline: makePipeline(), restoredOffsetX: offsets.offset(for: key))
        slots[key] = slot
        return slot
    }

    /// Saves `offsetX`, stops the slot's work and frees its place. No-op for a non-resident key.
    func release(_ key: BlockKey, offsetX: CGFloat) {
        guard let slot = slots.removeValue(forKey: key) else { return }
        offsets.save(offsetX, for: key)
        slot.invalidate()
    }

    /// Applies one gate evaluation. Exits run first so their places are free for entries.
    /// `windowKeys` should list the most visible shelves first; they win when capacity is short.
    func updateResidency(windowKeys: [BlockKey], offsetX: (BlockKey) -> CGFloat) -> Update {
        let transition = ShelfResidencyGate.transition(resident: residentKeys, window: windowKeys)
        var update = Update()
        for key in transition.exited {
            release(key, offsetX: offsetX(key))
            update.exited.append(key)
        }
        for key in transition.entered {
            if let slot = acquire(for: key) { update.entered.append(slot) } else { update.denied.append(key) }
        }
        return update
    }

    /// Inner card rasters of all resident shelves; zero when none is resident.
    var residentArtifactCount: Int {
        var total = 0
        for slot in slots.values { total += slot.rasterArtifactCount }
        return total
    }
}
#endif
