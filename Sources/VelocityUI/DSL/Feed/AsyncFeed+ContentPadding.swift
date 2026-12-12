// AsyncFeed+ContentPadding.swift

#if canImport(UIKit)
import SwiftUI

extension AsyncFeed {
    /// Adds space around the items while the feed itself stays edge to edge, like `List`'s
    /// `contentMargins`. Use this instead of SwiftUI `.padding`: the feed can't see outer padding,
    /// so `warmUp` would warm at the wrong width. A later call overrides the edges it names.
    public func contentPadding(_ edges: Edge.Set = .all, _ length: CGFloat) -> Self {
        var copy = self
        var p = copy.contentPadding
        if edges.contains(.top) { p.top = max(0, length) }
        if edges.contains(.leading) { p.leading = max(0, length) }
        if edges.contains(.bottom) { p.bottom = max(0, length) }
        if edges.contains(.trailing) { p.trailing = max(0, length) }
        copy.contentPadding = p
        return copy
    }
}
#endif
