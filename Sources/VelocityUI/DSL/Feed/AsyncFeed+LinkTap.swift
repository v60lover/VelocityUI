// AsyncFeed+LinkTap.swift

#if canImport(UIKit)
import SwiftUI

extension AsyncFeed {
    /// Registers a handler invoked on `@MainActor` when the user taps a link span
    /// (`TextRun(linkURL:)`), receiving the item, the URL and the tapped line of the link in window
    /// coordinates. Link taps fire instantly, even with `.onDoubleTap` set. Without this modifier,
    /// link text behaves like plain text.
    public func onLinkTap(_ handler: @escaping @MainActor (Item, URL, CGRect) -> Void) -> Self {
        var copy = self
        copy.onLinkTap = handler
        return copy
    }

    /// Links are live only while a handler is set, so the trampoline is installed or cleared to
    /// match the modifier on every pass.
    func syncLinkTap(on view: FeedScrollView<Item>, coordinator: Coordinator) {
        guard (onLinkTap != nil) != (view.onLinkTap != nil) else { return }
        if onLinkTap == nil {
            view.onLinkTap = nil
        } else {
            view.onLinkTap = { item, url, frame in coordinator.handleLinkTap(item, url, frame) }
        }
    }
}
#endif
