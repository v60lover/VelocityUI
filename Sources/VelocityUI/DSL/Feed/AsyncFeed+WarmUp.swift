// AsyncFeed+WarmUp.swift

#if canImport(UIKit)
import SwiftUI
import UIKit

extension AsyncFeed {
    /// Fills the layout cache and the image cache for the first `count` items before the feed is
    /// on screen, so its first frame shows content instead of placeholders. Call it on the same
    /// feed value you will mount: layout, spans, padding and cells all come from the feed itself.
    ///
    /// `containerWidth` defaults to the key window's width; pass it only when the feed won't fill
    /// the window. `contentPadding` is subtracted for you. Await or cancel the returned `Task`;
    /// cancelling stops new work, in-flight decodes finish. Idempotent for the same input.
    @MainActor
    @discardableResult
    public func warmUp(first count: Int = 8, containerWidth: CGFloat? = nil) -> Task<Void, Never> {
        let window = Self.keyWindow()
        let traits = window?.traitCollection ?? UITraitCollection.current
        return warmUp(
            first: count, containerWidth: containerWidth ?? window?.bounds.width ?? 0,
            scale: traits.displayScale,
            category: VContentSizeCategory(traits.preferredContentSizeCategory))
    }

    /// Explicit-traits form: tests pass the mounted view's scale and Dynamic Type category.
    @MainActor
    func warmUp(
        first count: Int, containerWidth width: CGFloat, scale rawScale: CGFloat, category: VContentSizeCategory
    ) -> Task<Void, Never> {
        let scale = max(1, rawScale)
        let head = Array(items.prefix(max(0, count)))
        guard !head.isEmpty, width > 0 else { return Task {} }

        let layoutWidth = contentPadding.layoutWidth(for: width)
        let tables = head.map { item in
            flatten(cellBuilder(item).renderBody, itemID: item.id, contentSizeCategory: category)
        }
        let widths = Self.warmUpMeasureWidths(items: head, width: layoutWidth, layout: layout, gridSpan: gridSpan)
        environment.warmUpLedger.recordWarmUp(itemIDs: head.map { AnyHashable($0.id) }, layoutWidth: layoutWidth)
        return Self.warmCaches(tables: tables, widths: widths, scale: scale, environment: environment)
    }

    @MainActor
    static func keyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first
    }

    /// Measures each table at its width into the layout cache, then prefetches its images, GIF
    /// first frames and video posters. Never opens a GIF player or an AVPlayer.
    static func warmCaches(
        tables: [NodeTable], widths: MeasureWidths, scale: CGFloat, environment: RenderEnvironment
    ) -> Task<Void, Never> {
        let cache = environment.layoutCache
        let pool = environment.textPool
        let actor = environment.imageActor
        let gifs = environment.gifActor
        let videos = environment.videoPreparation
        return Task {
            var allFragments: [[Fragment]] = []
            allFragments.reserveCapacity(tables.count)

            await withTaskGroup(of: [Fragment].self) { group in
                for (index, table) in tables.enumerated() {
                    let itemWidth = widths.width(at: index)
                    let key = CacheKey(layoutHash: table.layoutHash, width: itemWidth)
                    group.addTask {
                        if let entry = await cache.get(key) { return entry.fragments }
                        guard !Task.isCancelled else { return [] }
                        let layout = await measureNode(table, nodeIndex: 0, width: itemWidth, textPool: pool)
                        let fragments = extractFragments(table: table, layout: layout)
                        await cache.set(
                            CellEntry(layout: layout, fragments: fragments, appearanceHash: table.appearanceHash), for: key)
                        return fragments
                    }
                }
                for await fragments in group { allFragments.append(fragments) }
            }

            guard !Task.isCancelled else { return }

            await withTaskGroup(of: Void.self) { group in
                for fragment in allFragments.joined() {
                    guard !Task.isCancelled else { return }
                    let size = fragment.frame.size
                    switch fragment.content {
                    case .image(let d):
                        guard let url = d.url else { continue }
                        let mode = VContentMode(rawValue: d.contentMode) ?? .fit
                        let radius = d.cornerRadius
                        group.addTask {
                            // Nothing has scrolled yet: these items come into view next.
                            await actor.prefetch(
                                for: url, targetSize: size, contentMode: mode, cornerRadius: radius,
                                scale: scale, priority: .ahead)
                        }
                    case .gif(let d):
                        guard let url = d.url else { continue }
                        let mode = VContentMode(rawValue: d.contentMode) ?? .fit
                        let radius = d.cornerRadius
                        group.addTask {
                            await gifs.prefetchFirstFrame(
                                for: url, targetSize: size, scale: scale, contentMode: mode, cornerRadius: radius)
                        }
                    case .video(let d):
                        let mode = VContentMode(rawValue: d.contentMode) ?? .fit
                        let radius = d.cornerRadius
                        if let poster = d.posterURL {
                            group.addTask {
                                await actor.prefetch(
                                    for: poster, targetSize: size, contentMode: mode, cornerRadius: radius,
                                    scale: scale, priority: .ahead)
                            }
                        } else if let url = d.url {
                            group.addTask {
                                await videos.prefetchPoster(
                                    for: url, targetSize: size, scale: scale, contentMode: mode, cornerRadius: radius)
                            }
                        }
                    default:
                        continue
                    }
                }
            }
        }
    }
}
#endif
