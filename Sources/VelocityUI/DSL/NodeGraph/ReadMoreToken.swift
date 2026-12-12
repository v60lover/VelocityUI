// ReadMoreToken.swift

import Foundation

/// The tappable "… more" token drawn at the end of a text cut to its `lineLimit`.
/// The app owns the expanded state: a tap reaches `onNodeTap` with `action`, the app lifts the
/// limit and updates its items.
public struct ReadMoreToken: Sendable, Hashable {
    public let text: String
    public let color: VColorDescriptor
    /// Not part of `layoutHash`/`appearanceHash`, same as `.action(_:)`.
    public let action: ActionID

    public init(text: String, color: VColorDescriptor, action: ActionID) {
        self.text = text
        self.color = color
        self.action = action
    }
}
