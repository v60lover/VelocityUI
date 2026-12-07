// ShelfOffsetStore.swift

import CoreGraphics

/// A shelf's logical `contentOffset.x`, keyed by its stable `BlockKey`. It lives here rather than
/// on a pooled surface, because a surface resets when returned and must not carry one shelf's
/// offset into another.
struct ShelfOffsetStore {
    private var offsets: [BlockKey: CGFloat] = [:]

    mutating func save(_ x: CGFloat, for key: BlockKey) {
        if x == 0 { offsets[key] = nil } else { offsets[key] = x }
    }

    func offset(for key: BlockKey) -> CGFloat { offsets[key] ?? 0 }

    var count: Int { offsets.count }
}
