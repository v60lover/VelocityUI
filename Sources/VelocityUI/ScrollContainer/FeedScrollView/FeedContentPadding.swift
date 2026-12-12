// FeedContentPadding.swift

import CoreGraphics

/// Space the feed keeps around its items, in points. The feed itself stays edge to edge: the
/// padding becomes the scroll view's `contentInset`, and items are measured at the narrower width.
public struct FeedContentPadding: Sendable, Equatable {
    public var top: CGFloat
    public var leading: CGFloat
    public var bottom: CGFloat
    public var trailing: CGFloat

    public static let zero = FeedContentPadding()

    public init(top: CGFloat = 0, leading: CGFloat = 0, bottom: CGFloat = 0, trailing: CGFloat = 0) {
        self.top = max(0, top)
        self.leading = max(0, leading)
        self.bottom = max(0, bottom)
        self.trailing = max(0, trailing)
    }

    /// The width items are laid out in for a container `width` wide. The mounted feed and
    /// `warmUp` both go through this, so their cache keys match.
    public func layoutWidth(for width: CGFloat) -> CGFloat {
        max(0, width - leading - trailing)
    }
}
