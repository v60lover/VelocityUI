// WorkingRange.swift

import Foundation
import CoreGraphics

/// Combined layout + fragment snapshot for one cell slot.
/// Produced off-main during prefetch; read synchronously on the scroll path.
public struct CellEntry: Sendable {
    public let layout: ResolvedLayout
    public let fragments: [Fragment]
    /// Rasterized text bitmaps captured at the same time as the layout. A `LayoutCache` hit
    /// whose `rasterScale` still matches the live scale re-keys these to the requesting item
    /// (cheap — see `RenderPipeline`'s hit branch) instead of re-running
    /// `rasterizeTextArtifacts`, a full re-raster every time (VelocityUI-4uyk).
    let artifacts: [TextBitmapArtifact]
    /// Display scale in effect when `artifacts` was rasterized. A hit under a different scale
    /// means the pixels are stale — the reader must re-rasterize rather than reuse, even though
    /// the layout/fragments are still valid (geometry doesn't depend on scale).
    let rasterScale: CGFloat
    /// `NodeTable.appearanceHash` of the table `fragments` and `artifacts` were built from.
    /// `LayoutCache` keys on layout only, so a hit for a table with another appearance (a color
    /// change, or two items sharing a layout) must not reuse these fragments or pixels.
    let appearanceHash: Int?

    init(
        layout: ResolvedLayout, fragments: [Fragment], artifacts: [TextBitmapArtifact] = [],
        rasterScale: CGFloat = 0, appearanceHash: Int? = nil
    ) {
        self.layout = layout
        self.fragments = fragments
        self.artifacts = artifacts
        self.rasterScale = rasterScale
        self.appearanceHash = appearanceHash
    }

    func hasAppearance(of table: NodeTable) -> Bool {
        appearanceHash == table.appearanceHash
    }

    /// This `LayoutCache` entry fit for `table`'s slot, or `nil` when it was built for another
    /// appearance. Fragments are re-derived from `table`, since blockIDs differ per item.
    func materialized(for table: NodeTable) -> CellEntry? {
        guard hasAppearance(of: table) else { return nil }
        return CellEntry(
            layout: layout,
            fragments: textRasterFrames(extractFragments(table: table, layout: layout), artifacts: artifacts),
            artifacts: artifacts, rasterScale: rasterScale, appearanceHash: appearanceHash
        )
    }
}

/// O(1) ring-buffer cache of CellEntry for items near the visible range — no hashing or
/// per-lookup allocation, required for the synchronous 120Hz scroll path.
@MainActor
public final class WorkingRange {
    private var buffer: [CellEntry?]
    private var rangeStart: Int = 0
    public let capacity: Int

    public init(capacity: Int = 60) {
        self.capacity = capacity
        self.buffer = [CellEntry?](repeating: nil, count: capacity)
    }

    /// O(1) — returns layout + fragments together. No allocation on read path.
    public func entry(at index: Int) -> CellEntry? {
        let offset = index - rangeStart
        guard offset >= 0, offset < capacity else { return nil }
        return buffer[offset]
    }

    /// Convenience for tests and spike code that only need the layout.
    public func layout(at index: Int) -> ResolvedLayout? {
        entry(at: index)?.layout
    }

    /// Primary commit — called by RenderPipeline after measure + extractFragments.
    /// Idempotent: a plain array-index write, so racing callers writing identical data for the
    /// same index just overwrite the same slot.
    public func commit(_ layout: ResolvedLayout, _ fragments: [Fragment], at index: Int) {
        let offset = index - rangeStart
        guard offset >= 0, offset < capacity else { return }
        buffer[offset] = CellEntry(layout: layout, fragments: fragments)
    }

    /// Test/fixture convenience — commits with an empty fragment list. Production code should
    /// use `commit(_:_:at:)`.
    public func commit(_ layout: ResolvedLayout, at index: Int) {
        commit(layout, [], at: index)
    }

    /// Slide the window forward. O(shift) — runs in pipeline Task, not on scroll path.
    public func advance(to newStart: Int) {
        let shift = newStart - rangeStart
        guard shift > 0 else { return }
        if shift >= capacity {
            buffer = [CellEntry?](repeating: nil, count: capacity)
        } else {
            buffer.removeFirst(shift)
            buffer.append(contentsOf: [CellEntry?](repeating: nil, count: shift))
        }
        rangeStart = newStart
    }

    /// Resets the ring buffer to start at `newStart`, clearing all entries.
    /// Use when the visible range moves backward past the current window start.
    /// O(capacity) — acceptable on a direction change; not called on the scroll path.
    public func resetRange(to newStart: Int) {
        precondition(newStart < rangeStart || rangeStart == 0,
            "resetRange(to:) is for backward scroll; use advance(to:) to move forward")
        buffer = [CellEntry?](repeating: nil, count: capacity)
        rangeStart = newStart
    }

    public func invalidateAll() {
        buffer = [CellEntry?](repeating: nil, count: capacity)
        rangeStart = 0
    }

    /// Drops one stale item while preserving other resolved slots in the window.
    public func invalidate(at index: Int) {
        let offset = index - rangeStart
        guard offset >= 0, offset < capacity else { return }
        buffer[offset] = nil
    }

    public var currentRangeStart: Int { rangeStart }
}
