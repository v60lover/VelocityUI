// FeedScrollView+LongPress.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

extension FeedScrollView {

    /// Resolves a long press outside selectable text. Deepest tagged-or-media node wins, so a
    /// photo inside a tagged card is `.media` and a tagged photo is `.action`. Rect in content space.
    func resolveLongPressTarget(at contentPoint: CGPoint, in index: Int) -> (LongPressTarget, CGRect)? {
        if let hit = resolveShelfCardAction(at: contentPoint, in: index) {
            return (.action(hit.actionID), hit.rect)
        }
        guard index < tables.count, let cellFrame = frameMap[index],
              let layout = currentLayout(at: index) else { return nil }
        let hit = NodeHitTest.deepest(
            in: layout, table: tables[index], origin: cellFrame.origin, at: contentPoint
        ) { table, nodeIndex -> LongPressTarget? in
            if let id = table.actionID(at: nodeIndex) { return .action(id) }
            switch table.nodes[nodeIndex] {
            case .image, .gif, .video: return .media
            default: return nil
            }
        }
        guard let hit else { return (.cell, cellFrame) }
        if case .media = hit.value { return (.media, hit.drawRect) }
        return (hit.value, hit.rect)
    }
}
#endif
