// AsyncFeed+ItemAnimation.swift

#if canImport(UIKit)
import SwiftUI

extension AsyncFeed {
    /// How inserted, removed and moved items animate; `.default` unless changed. Pass `nil` to apply
    /// every change instantly. To skip animation for one update only, assign the items inside
    /// `withTransaction` with `disablesAnimations = true`. Only changes on screen animate, and
    /// none do while Reduce Motion is on.
    public func itemAnimation(_ animation: FeedItemAnimation?) -> Self {
        var copy = self
        copy.itemAnimation = animation
        return copy
    }
}
#endif
