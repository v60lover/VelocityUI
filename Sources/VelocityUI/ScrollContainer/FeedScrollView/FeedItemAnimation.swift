// FeedItemAnimation.swift

import Foundation

/// How `AsyncFeed` animates items being inserted, removed or moved: new posts fade in, removed ones
/// fade out, and the posts around them slide to their new places. Changes off screen never animate.
public struct FeedItemAnimation: Sendable, Equatable {
    /// Length of the fade and slide, in seconds.
    public var duration: TimeInterval

    public init(duration: TimeInterval) {
        self.duration = duration
    }

    /// 0.25 s, ease-in-ease-out.
    public static let `default` = FeedItemAnimation(duration: 0.25)
}
