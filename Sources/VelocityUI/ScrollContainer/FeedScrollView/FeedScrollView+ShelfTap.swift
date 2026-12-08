// FeedScrollView+ShelfTap.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

extension FeedScrollView {
    /// Resolves a tap that lands on a hosted shelf's card to that card's deepest `.action` tag.
    /// The rect is in feed content space and already reflects the shelf's current horizontal
    /// offset. `nil` when the point is outside every shelf of row `index`, or on untagged space.
    func resolveShelfCardAction(at contentPoint: CGPoint, in index: Int) -> TappedActionHit? {
        for host in shelves.hosts.values where host.itemIndex == index && host.frame.contains(contentPoint) {
            let offsetX = host.currentOffsetX
            let local = CGPoint(x: contentPoint.x - host.frame.minX + offsetX, y: contentPoint.y - host.frame.minY)
            guard let hit = host.controller.actionHit(atContentPoint: local) else { continue }
            let rect = hit.rect.offsetBy(dx: host.frame.minX - offsetX, dy: host.frame.minY)
            return TappedActionHit(actionID: hit.actionID, rect: rect)
        }
        return nil
    }
}
#endif
