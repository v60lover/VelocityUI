// FeedScrollView+LinkTap.swift

#if canImport(UIKit)
import UIKit

extension FeedScrollView {

    /// The link under `contentPoint` with its touched line segment in content coordinates.
    /// Nil while `onLinkTap` is unset, so link text then behaves like plain text.
    func resolveTappedLink(at contentPoint: CGPoint, in index: Int) -> (url: URL, rect: CGRect)? {
        guard onLinkTap != nil, let hit = resolveTextNode(at: contentPoint, in: index),
              textHasLinks(hit.descriptor) else { return nil }
        let origin = hit.drawRect.origin
        let wrapWidth = textWrapWidth(hit.descriptor, columnWidth: measureWidth(for: containerWidth, at: index))
        let local = CGPoint(x: contentPoint.x - origin.x, y: contentPoint.y - origin.y)
        guard let link = textLinkHit(in: hit.descriptor, wrapWidth: wrapWidth, at: local) else { return nil }
        return (link.url, link.rect.offsetBy(dx: origin.x, dy: origin.y))
    }
}
#endif
