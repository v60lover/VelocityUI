// LiveLayerNode.swift

import CoreGraphics
import Foundation
import QuartzCore

/// Content of a `LiveLayerNode`: a Sendable description that can build a live layer tree on main
/// and draw any of its frames as a bitmap off main. Equal values must build identical trees.
public protocol LiveLayerContent: Sendable, Hashable {
    /// Length of one play-through, in seconds; `.loop` phase is taken modulo this.
    var duration: TimeInterval { get }
    /// Builds the layer tree with its animations, authored to start at local time 0. Main thread;
    /// mounts are budgeted per frame, so keep it to building layers (no I/O, no parsing).
    @MainActor func makeLayer(size: CGSize) -> CALayer
    /// Draws one frame off main: `progress` 0 is the first frame, 1 the final one.
    /// nil shows no poster (the slot stays empty).
    func poster(progress: Double, size: CGSize, scale: CGFloat) -> CGImage?
}

/// How a live layer plays.
public enum LivePlayback: Sendable, Hashable {
    /// Plays once each time `trigger` changes, then rests on the final frame. First sight of an
    /// item only records the trigger, so items never play just by scrolling into view.
    case once
    /// Plays while visible, continuing by wall clock after the item scrolls away and back.
    case loop
}

/// Flattened form of `LiveLayerNode`. Carries values only; playback is decided on the main actor.
public struct LiveLayerDescriptor: Sendable {
    public let content: any LiveLayerContent
    public let size: CGSize
    public let playback: LivePlayback
    public let trigger: Int
    public let layoutHash: Int
    public let appearanceHash: Int
}

/// A fixed-size slot showing a bitmap poster at rest and a live `CALayer` tree while it plays.
///
/// - The live layer is built on main only when the item plays and only a few exist at once;
///   the rest of the time the slot is a plain bitmap, so scrolling costs the same as an image.
/// - `trigger` is plain data, e.g. a tap counter: a change plays a `.once` animation one time.
///   It is appearance-only and never re-measures the cell.
/// - Give it `.renderID(_:)` to keep its playback state when siblings move.
/// - It is also the path for any custom `CALayer`: draw a static one as the `poster`, animate one
///   with `.loop`, and return a nil poster for content such as a `CAMetalLayer`.
public struct LiveLayerNode: RenderNode {
    public let content: any LiveLayerContent
    public let size: CGSize
    public let playback: LivePlayback
    public let trigger: Int

    public init<Content: LiveLayerContent>(
        _ content: Content, size: CGSize, playback: LivePlayback = .once, trigger: Int = 0
    ) {
        self.content = content
        self.size = size
        self.playback = playback
        self.trigger = trigger
    }

    /// Geometry is the fixed size only.
    public var layoutHash: Int {
        var h = Hasher()
        h.combine("live")
        h.combine(size.width)
        h.combine(size.height)
        return h.finalize()
    }

    /// What is drawn and when it plays.
    public var appearanceHash: Int {
        var h = Hasher()
        h.combine(AnyHashable(content))
        h.combine(playback)
        h.combine(trigger)
        return h.finalize()
    }

    var descriptor: LiveLayerDescriptor {
        LiveLayerDescriptor(
            content: content, size: size, playback: playback, trigger: trigger,
            layoutHash: layoutHash, appearanceHash: appearanceHash)
    }
}
