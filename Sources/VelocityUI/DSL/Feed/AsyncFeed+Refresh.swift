// AsyncFeed+Refresh.swift

#if canImport(UIKit)
import SwiftUI

extension AsyncFeed {
    /// Adds pull-to-refresh. The spinner shows while `handler` runs and hides when it returns;
    /// one pull runs it once. Update `items` inside the handler: new items at the top appear in
    /// place, since the feed is at the top while refreshing.
    ///
    /// Under a large-title navigation bar UIKit hosts the spinner inside the bar, so the feed must
    /// extend beneath the bar: add `.ignoresSafeArea()`, as `List` does. Otherwise the bar and the
    /// feed disagree about the spinner's position and it flickers.
    public func onRefresh(_ handler: @escaping @MainActor () async -> Void) -> Self {
        var copy = self
        copy.onRefresh = handler
        return copy
    }

    /// The view's refresh control exists only while a handler is set, so the trampoline is
    /// installed or cleared to match the modifier on every pass.
    func syncRefresh(on view: FeedScrollView<Item>, coordinator: Coordinator) {
        guard (onRefresh != nil) != (view.onRefresh != nil) else { return }
        if onRefresh == nil {
            view.onRefresh = nil
        } else {
            view.onRefresh = { await coordinator.handleRefresh() }
        }
    }
}
#endif
