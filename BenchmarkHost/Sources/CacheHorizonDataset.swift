// CacheHorizonDataset.swift

import Foundation
import VelocityUI

/// One transcript entry for the cache-horizon scenario. Content is derived from `id` and `kind`
/// only, so every run builds byte-identical items.
struct HorizonItem: Identifiable, Sendable, Equatable {
    enum Kind: Int, CaseIterable, Sendable {
        case plainText, paragraphs, image
    }

    let id: Int
    let kind: Kind
}

/// Deterministic mixed transcript sized to cross every cache limit: more items than `LayoutCache`
/// holds, more text rasters than `BitmapCache` budgets, more distinct images than
/// `ImageActor`'s 64 MB cache holds.
enum CacheHorizonDataset {
    static let defaultItemCount = 2_400

    static func items(count: Int = defaultItemCount) -> [HorizonItem] {
        (0..<count).map { HorizonItem(id: $0, kind: kind(forItem: $0)) }
    }

    /// Fixed cycle: mostly text, with a multi-paragraph answer or an image every few items.
    static func kind(forItem id: Int) -> HorizonItem.Kind {
        switch id % 12 {
        case 1, 4, 5, 9: return .paragraphs
        case 8, 11: return .image
        default: return .plainText
        }
    }

    /// Text blocks for one item, unique per id so `LayoutCache` (keyed by content hash) cannot
    /// share entries between items.
    static func paragraphs(for item: HorizonItem) -> [String] {
        let n = item.id
        switch item.kind {
        case .plainText:
            return ["Message \(n): the quick brown fox jumps over the lazy dog, then reads a longer line so this wraps onto a second line at phone width (\(n * 7919 % 1009))."]
        case .paragraphs:
            return [
                "Section \(n)",
                "Some text for item \(n), long enough to wrap onto a second line at phone width.",
                "First point \(n), second point \(n * 3), third point \(n * 5).",
            ]
        case .image:
            return ["Photo \(n)"]
        }
    }

    /// Distinct URL per image item (the `sig` query is ignored by the CDN) so each is its own cache key.
    static func imageURL(for item: HorizonItem) -> URL {
        let photo = BenchmarkPhotoIDs.table[item.id % BenchmarkPhotoIDs.table.count]
        return URL(string: "https://images.unsplash.com/photo-\(photo)?w=800&h=450&fit=crop&q=80&sig=\(item.id)")!
    }
}
