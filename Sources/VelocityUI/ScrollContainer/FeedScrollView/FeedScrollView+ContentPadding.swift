// FeedScrollView+ContentPadding.swift

#if canImport(UIKit)
import UIKit

extension FeedScrollView {
    /// Layout width for a container `width` wide: the container minus the side padding.
    func layoutWidth(for width: CGFloat) -> CGFloat {
        contentPadding.layoutWidth(for: width)
    }

    /// Moves the padding into `contentInset`. The content then fits exactly between the side
    /// insets, so there is no horizontal scrolling; a feed resting at the top stays at the top.
    func applyContentPadding() {
        let p = contentPadding
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let inset = UIEdgeInsets(
            top: p.top, left: rtl ? p.trailing : p.leading,
            bottom: p.bottom, right: rtl ? p.leading : p.trailing)
        guard contentInset != inset else { return }
        let wasAtTop = contentOffset.y <= -adjustedContentInset.top + 0.5
        contentInset = inset
        var offset = contentOffset
        offset.x = -adjustedContentInset.left
        if wasAtTop { offset.y = -adjustedContentInset.top }
        contentOffset = offset
        setNeedsLayout()
    }
}
#endif
