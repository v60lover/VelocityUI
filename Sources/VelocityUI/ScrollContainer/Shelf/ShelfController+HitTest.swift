// ShelfController+HitTest.swift

#if canImport(UIKit)
import CoreGraphics

extension ShelfController {
    /// Index of the card whose frame contains `x` (shelf content space), or `nil` in a gap or
    /// past the ends. Frames are sorted and non-overlapping, so this is a binary search.
    func cardIndex(atContentX x: CGFloat) -> Int? {
        var lo = 0, hi = frames.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if frames[mid].maxX <= x { lo = mid + 1 } else { hi = mid }
        }
        guard lo < frames.count, frames[lo].minX <= x else { return nil }
        return lo
    }

    /// The deepest `.action`-tagged node of the card under `point` (shelf content space: x already
    /// includes the scroll offset). Rect is in shelf content space. `nil` for gaps, untagged areas
    /// and cards whose layout is not committed yet.
    func actionHit(atContentPoint point: CGPoint) -> (actionID: ActionID, rect: CGRect)? {
        guard let index = cardIndex(atContentX: point.x), index < tables.count,
              let entry = committedEntry(for: tables[index], at: index) else { return nil }
        return NodeHitTest.deepest(
            in: entry.layout, table: tables[index], origin: frames[index].origin, at: point
        ) { table, nodeIndex in table.actionID(at: nodeIndex) }.map { ($0.value, $0.rect) }
    }
}
#endif
