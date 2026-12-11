// AsyncFeed+WarmUp.swift

#if canImport(UIKit)
import SwiftUI
import UIKit

extension AsyncFeed {
    /// Warms `environment.layoutCache` and `environment.imageActor`'s image cache before first mount.
    /// Call before assigning `items`, typically inside a `Task` in the data-loading path; await the
    /// returned `Task` so both caches populate before `layoutSubviews` fires.
    ///
    /// `width`/`scale`/`contentSizeCategory`/`layout`/`gridSpan` must match what `FeedScrollView` uses at mount —
    /// a mismatch is a silent `CacheKey` miss (one gray frame, no crash). Pass a bounded head-set
    /// (first 10–20 items); there's no internal fan-out cap.
    ///
    /// Cancelling the returned `Task` stops new prefetches; in-flight decodes finish naturally.
    /// Idempotent for the same items/width/scale/layout.
    @MainActor
    public static func warmUp(
        items: [Item],
        width: CGFloat,
        scale: CGFloat,
        environment: RenderEnvironment,
        layout: GridLayout = .vertical(),
        contentSizeCategory: VContentSizeCategory = .unspecified,
        gridSpan: (@MainActor (Item) -> GridSpan)? = nil,
        cellBuilder: @escaping @MainActor (Item) -> Cell
    ) -> Task<Void, Never> {
        guard !items.isEmpty else { return Task {} }

        // Mirror the scale floor in FeedScrollView.spawnMediaFetches — a sub-1 or zero scale would
        // produce a different ImageCacheKey than mount-time uses, so the warmUp hit never lands.
        let capturedScale = max(1, scale)
        let tables = items.map { item in
            flatten(cellBuilder(item).renderBody, itemID: item.id, contentSizeCategory: contentSizeCategory)
        }
        let cache = environment.layoutCache
        let pool = environment.textPool
        let actor = environment.imageActor
        let widths = warmUpMeasureWidths(items: items, width: width, layout: layout, gridSpan: gridSpan)

        return Task {
            var allFragments: [[Fragment]] = []
            allFragments.reserveCapacity(tables.count)

            await withTaskGroup(of: [Fragment].self) { group in
                for (index, table) in tables.enumerated() {
                    let itemWidth = widths.width(at: index)
                    let key = CacheKey(layoutHash: table.layoutHash, width: itemWidth)
                    group.addTask {
                        if let entry = await cache.get(key) {
                            return entry.fragments
                        }
                        guard !Task.isCancelled else { return [] }
                        let layout = await measureNode(
                            table, nodeIndex: 0,
                            width: itemWidth,
                            textPool: pool
                        )
                        let fragments = extractFragments(table: table, layout: layout)
                        await cache.set(
                            CellEntry(layout: layout, fragments: fragments, appearanceHash: table.appearanceHash), for: key
                        )
                        return fragments
                    }
                }
                for await fragments in group {
                    allFragments.append(fragments)
                }
            }

            guard !Task.isCancelled else { return }

            await withTaskGroup(of: Void.self) { group in
                for fragments in allFragments {
                    for fragment in fragments {
                        guard case .image(let d) = fragment.content, let url = d.url else { continue }
                        guard !Task.isCancelled else { return }
                        let u = url
                        let s = fragment.frame.size
                        let r = d.cornerRadius
                        let m = VContentMode(rawValue: d.contentMode) ?? .fit
                        group.addTask {
                            // Pre-mount warm-up: nothing has scrolled yet, so these items are
                            // "coming into view next" rather than "already scrolled past".
                            await actor.prefetch(for: u, targetSize: s, contentMode: m, cornerRadius: r, scale: capturedScale, priority: .ahead)
                        }
                    }
                }
            }
        }
    }
}
#endif
