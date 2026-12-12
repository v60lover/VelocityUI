// FeedScrollView+TextSpanTap.swift

#if canImport(UIKit)
import UIKit

extension FeedScrollView {

    /// The tappable text span under `contentPoint` with its touched line segment in content
    /// coordinates. Action spans always count; links only while `onLinkTap` is set, so link text
    /// otherwise behaves like plain text.
    func resolveTappedTextSpan(at contentPoint: CGPoint, in index: Int) -> (target: TextSpanTarget, rect: CGRect)? {
        guard let hit = resolveTextNode(at: contentPoint, in: index) else { return nil }
        let includeLinks = onLinkTap != nil
        guard hit.descriptor.readMore != nil
                || hit.descriptor.runs.contains(where: { $0.action != nil || (includeLinks && $0.linkURL != nil) })
        else { return nil }
        let origin = hit.drawRect.origin
        let wrapWidth = textWrapWidth(hit.descriptor, columnWidth: measureWidth(for: containerWidth, at: index))
        let local = CGPoint(x: contentPoint.x - origin.x, y: contentPoint.y - origin.y)
        guard let span = textSpanHit(in: hit.descriptor, wrapWidth: wrapWidth, at: local, includeLinks: includeLinks)
        else { return nil }
        return (span.target, span.rect.offsetBy(dx: origin.x, dy: origin.y))
    }

    /// Sends a text span tap to `onLinkTap` or `onNodeTap`.
    func fireTextSpan(_ target: TextSpanTarget, rect: CGRect, at index: Int) {
        let windowRect = convert(rect, to: nil)
        switch target {
        case .link(let url): onLinkTap?(items[index], url, windowRect)
        case .action(let id): onNodeTap?(items[index], id, windowRect)
        }
    }
}
#endif
