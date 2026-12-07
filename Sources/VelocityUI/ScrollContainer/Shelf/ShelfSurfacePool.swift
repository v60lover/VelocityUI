// ShelfSurfacePool.swift

#if canImport(UIKit)
import CoreGraphics

/// Bounded pool of `ShelfScrollSurface`s for VISIBLE shelves only. It is a subset of the residency
/// slots: evicting a surface never releases the shelf's `ShelfResidencySlot`, and offsets are never
/// stored here -- the caller records the reported `offsetX` in the residency layer. Owned by
/// `RenderEnvironment`; it never creates more than `capacity` surfaces.
@MainActor
final class ShelfSurfacePool {
    struct Lease {
        let surface: ShelfScrollSurface
        /// The shelf that lost this surface to make room, if any, with its `contentOffset.x`.
        let evicted: Evicted?
    }

    struct Evicted: Equatable {
        let key: BlockKey
        let offsetX: CGFloat
    }

    private struct Held {
        let surface: ShelfScrollSurface
        var fraction: CGFloat
        let order: Int
    }

    let capacity: Int
    private var free: [ShelfScrollSurface] = []
    private var held: [BlockKey: Held] = [:]
    private var nextOrder = 0

    nonisolated init(capacity: Int) {
        precondition(capacity > 0, "ShelfSurfacePool needs a positive capacity")
        self.capacity = capacity
    }

    var heldCount: Int { held.count }
    var idleCount: Int { free.count }
    /// Surfaces alive in this pool; never exceeds `capacity`.
    var liveCount: Int { held.count + free.count }
    var heldKeys: Set<BlockKey> { Set(held.keys) }
    func surface(for key: BlockKey) -> ShelfScrollSurface? { held[key]?.surface }

    /// Idempotent for a held key (refreshes its fraction). When full, evicts the least-visible held
    /// surface if `visibleFraction` beats it; otherwise returns `nil` (the shelf stays surface-less).
    func acquire(for key: BlockKey, visibleFraction: CGFloat) -> Lease? {
        if var existing = held[key] {
            existing.fraction = visibleFraction
            held[key] = existing
            return Lease(surface: existing.surface, evicted: nil)
        }
        var evicted: Evicted?
        let surface: ShelfScrollSurface
        if let reused = free.popLast() {
            surface = reused
        } else if held.count < capacity {
            surface = ShelfScrollSurface()
        } else {
            guard let victim = leastVisible(), visibleFraction > victim.value.fraction else { return nil }
            evicted = Evicted(key: victim.key, offsetX: victim.value.surface.contentOffset.x)
            held[victim.key] = nil
            victim.value.surface.reset()
            surface = victim.value.surface
        }
        held[key] = Held(surface: surface, fraction: visibleFraction, order: nextOrder)
        nextOrder += 1
        return Lease(surface: surface, evicted: evicted)
    }

    func updateVisibleFraction(_ fraction: CGFloat, for key: BlockKey) {
        held[key]?.fraction = fraction
    }

    /// Resets the surface and returns it for reuse. Returns its last `contentOffset.x` for the
    /// caller to record in the residency layer; `nil` for a key without a surface.
    @discardableResult
    func release(_ key: BlockKey) -> CGFloat? {
        guard let entry = held.removeValue(forKey: key) else { return nil }
        let offsetX = entry.surface.contentOffset.x
        entry.surface.reset()
        free.append(entry.surface)
        return offsetX
    }

    /// Memory-pressure hook: drops every idle surface and releases held ones not in `keys`.
    /// Returns the released shelves with their offsets for the caller to record.
    @discardableResult
    func trim(keepingVisible keys: Set<BlockKey>) -> [Evicted] {
        free.removeAll()
        var released: [Evicted] = []
        for key in held.keys.sorted(by: { held[$0]!.order < held[$1]!.order }) where !keys.contains(key) {
            if let offsetX = release(key) { released.append(Evicted(key: key, offsetX: offsetX)) }
        }
        free.removeAll()
        return released
    }

    /// Lowest fraction wins eviction; the older lease goes first on a tie.
    private func leastVisible() -> (key: BlockKey, value: Held)? {
        held.min { a, b in
            a.value.fraction != b.value.fraction ? a.value.fraction < b.value.fraction : a.value.order < b.value.order
        }.map { (key: $0.key, value: $0.value) }
    }
}
#endif
