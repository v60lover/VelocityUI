// AsyncFeed+DoubleTap.swift

#if canImport(UIKit)
import SwiftUI

extension AsyncFeed {
    /// Registers a handler invoked on `@MainActor` when the user double-taps untagged space of a
    /// cell (e.g. double-tap-to-like), receiving the item and its frame in window coordinates.
    /// Single taps on untagged space then wait ~0.3s for a possible second tap before `onTap`
    /// fires; taps on `.action(_:)` nodes stay instant and cannot be double-tapped.
    public func onDoubleTap(_ handler: @escaping @MainActor (Item, CGRect) -> Void) -> Self {
        var copy = self
        copy.onDoubleTap = handler
        return copy
    }

    /// The view's double-tap recognizer exists only while a handler is set, so the trampoline is
    /// installed or cleared to match the modifier on every pass.
    func syncDoubleTap(on view: FeedScrollView<Item>, coordinator: Coordinator) {
        guard (onDoubleTap != nil) != (view.onDoubleTap != nil) else { return }
        if onDoubleTap == nil {
            view.onDoubleTap = nil
        } else {
            view.onDoubleTap = { item, frame in coordinator.handleDoubleTap(item, frame) }
        }
    }
}
#endif
