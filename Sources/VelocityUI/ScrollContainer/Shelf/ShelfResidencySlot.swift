// ShelfResidencySlot.swift

#if canImport(UIKit)
import CoreGraphics

/// One resident shelf's inner ring: a horizontal `WorkingRange` plus its own `RenderPipeline`.
/// One pipeline per shelf is required, because `onIndexBoundary` dedups by warm range alone and
/// two shelves sharing a pipeline would starve each other.
@MainActor
final class ShelfResidencySlot {
    struct RingAdvance: Equatable {
        let leadingCard: Int
        let warmRange: Range<Int>
    }

    let key: BlockKey
    let workingRange: WorkingRange
    let pipeline: RenderPipeline
    /// Inner card raster repair; same coalescing type the outer feed uses.
    let repair = RasterRepairScheduler()
    /// `contentOffset.x` saved when this shelf last left the window, for the controller to restore.
    let restoredOffsetX: CGFloat
    private(set) var warmRange: Range<Int> = 0..<0
    private(set) var advanceCount = 0
    private var tracker = ShelfCardBoundaryTracker()

    init(key: BlockKey, workingRange: WorkingRange, pipeline: RenderPipeline, restoredOffsetX: CGFloat) {
        self.key = key
        self.workingRange = workingRange
        self.pipeline = pipeline
        self.restoredOffsetX = restoredOffsetX
    }

    /// Synchronous and allocation-free unless a boundary was crossed. Returns the new warm window
    /// only when the leading card changed; the caller then spawns one `onIndexBoundary` Task.
    func advanceIfCrossed(
        offsetX: CGFloat, viewportWidth: CGFloat, frames: [CGRect], ahead: Int, behind: Int
    ) -> RingAdvance? {
        guard let leading = tracker.crossing(offsetX: offsetX, frames: frames) else { return nil }
        let visible = LayoutAxis.horizontal.visibleIndexRange(
            in: frames, start: offsetX, end: offsetX + viewportWidth)
        let window = max(0, visible.lowerBound - behind) ..< min(frames.count, visible.upperBound + ahead)
        warmRange = window
        advanceCount += 1
        return RingAdvance(leadingCard: leading, warmRange: window)
    }

    /// Inner card rasters held by this shelf right now, for the `BitmapCache` budget.
    var rasterArtifactCount: Int {
        RasterArtifactCounter.count(in: warmRange, workingRange: workingRange)
    }

    /// Stops all work for this slot. Late writes from cancelled tasks land in the dead ring,
    /// which nothing reads or counts.
    func invalidate() {
        repair.cancel()
        workingRange.invalidateAll()
        warmRange = 0..<0
        tracker.reset()
        let pipeline = self.pipeline
        Task { await pipeline.markInvalidated() }
    }
}
#endif
