// RenderPipeline+IndexBoundary.swift

#if canImport(UIKit)
import CoreGraphics

extension RenderPipeline {
    /// Notifies the pipeline that the warm window changed. No-op if `warmRange` is unchanged
    /// since the last call; otherwise cancels and replaces the running prefetch task.
    ///
    /// - Parameters:
    ///   - warmRange: exact index range to measure/prefetch, already computed by the caller;
    ///     re-clamped to `0..<tables.count` defensively.
    ///   - leadingIndex: real current top-visible index, used only to classify each prefetch
    ///     as `.ahead`/`.behind` by `direction`.
    ///   - tables: NodeTables in display order, parallel to the item array.
    ///   - availableWidth: the measure width — must be the exact width every other read site
    ///     (`FeedScrollView`'s own `CacheKey` lookups) uses, or writes here silently miss reads.
    ///   - scale: captured at the `@MainActor` call site so `ImageCacheKey` matches mount time's.
    ///   - direction: real scroll-travel direction from `contentOffset` deltas; determines
    ///     which side of `leadingIndex` is `.ahead` vs `.behind`.
    ///   - invalidate: when `true`, runs the invalidation reset (same body as `markInvalidated()`)
    ///     BEFORE the `warmRange == lastWarmRange` dedup guard below, inside this same actor
    ///     call. Callers use this instead of a separate `markInvalidated()` Task so "invalidate"
    ///     and "schedule the replacement" can never be reordered by the scheduler — the actor
    ///     serializes them into one op.
    public func onIndexBoundary(
        warmRange: Range<Int>,
        leadingIndex: Int,
        workingRange: WorkingRange,
        tables: [NodeTable],
        availableWidth: CGFloat,
        scale: CGFloat,
        direction: ScrollDirection = .down,
        invalidate: Bool = false,
        isTableCurrent: (@MainActor @Sendable (Int) -> Bool)? = nil
    ) {
        onIndexBoundary(
            warmRange: warmRange, leadingIndex: leadingIndex, workingRange: workingRange, tables: tables,
            widths: .uniform(availableWidth), scale: scale, direction: direction, invalidate: invalidate,
            isTableCurrent: isTableCurrent)
    }
}
#endif
