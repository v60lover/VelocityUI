// AsyncFeed+ZoomSource.swift

#if canImport(UIKit)
import SwiftUI

extension AsyncFeed {
    /// Connects the feed to a zoom transition: through `source` the transition can read a cell's
    /// window frame and image, hide the cell while its card is in flight, and scroll the item into
    /// view. `source` is held weakly, so the caller keeps it alive (e.g. `@State`). Passing
    /// another source, or removing the modifier, detaches the feed from the old one.
    public func zoomSource(_ source: FeedZoomSource<Item.ID>) -> Self {
        var copy = self
        copy.zoomSource = source
        return copy
    }
}
#endif
