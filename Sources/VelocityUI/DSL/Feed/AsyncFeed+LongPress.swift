// AsyncFeed+LongPress.swift

#if canImport(UIKit)
import SwiftUI

extension AsyncFeed {
    /// Registers a handler invoked on `@MainActor` when a long press begins outside selectable
    /// text (a press on text starts a text selection instead). Receives the item, what was pressed
    /// (`LongPressTarget`) and its frame in window coordinates, e.g. to lift a photo into a preview.
    /// A press that moves becomes a scroll and never fires this.
    public func onLongPress(_ handler: @escaping @MainActor (Item, LongPressTarget, CGRect) -> Void) -> Self {
        var copy = self
        copy.onLongPress = handler
        return copy
    }
}
#endif
