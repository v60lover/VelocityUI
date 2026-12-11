// AnimationModifier.swift

import Foundation

/// A one-shot Core Animation on a node's own layer, described as a value so it can cross Layer 2.
/// Animates only properties the render server interpolates without redrawing the bitmap, and is
/// never kept: the layer returns to its resting state when it ends.
public struct NodeAnimation: Sendable, Hashable {
    /// A layer property that does not change the node's bitmap.
    public enum Property: Sendable, Hashable {
        case scale, opacity, translationX, translationY, rotation

        /// The `CAKeyframeAnimation.keyPath` this property drives.
        public var keyPath: String {
            switch self {
            case .scale: "transform.scale"
            case .opacity: "opacity"
            case .translationX: "transform.translation.x"
            case .translationY: "transform.translation.y"
            case .rotation: "transform.rotation.z"
            }
        }
    }

    public let property: Property
    public let values: [Double]
    /// Fractions in `0...1`, one per value; nil spaces the values evenly.
    public let keyTimes: [Double]?
    public let duration: TimeInterval

    /// Keyframes over `duration` seconds. Start and end at the resting value (1 for scale and
    /// opacity, 0 otherwise) so the end of the animation does not jump.
    public static func keyframes(
        _ property: Property, values: [Double], keyTimes: [Double]? = nil, duration: TimeInterval
    ) -> NodeAnimation {
        precondition(values.count >= 2, "NodeAnimation needs at least two values")
        precondition(keyTimes.map { $0.count == values.count } ?? true, "keyTimes must match values")
        precondition(duration > 0, "NodeAnimation duration must be positive")
        return NodeAnimation(property: property, values: values, keyTimes: keyTimes, duration: duration)
    }

    /// Grows to `scale` and back: `1 → scale → 1`.
    public static func pulse(scale: Double = 1.3, duration: TimeInterval = 0.3) -> NodeAnimation {
        keyframes(.scale, values: [1, scale, 1], duration: duration)
    }
}

/// A node's animation and the value that fires it, as stored on `NodeTable`.
public struct NodeAnimationBinding: Sendable, Hashable {
    public let animation: NodeAnimation
    public let trigger: Int
}

/// Transparent Layer-1 wrapper produced by `.animation(_:trigger:)` and consumed by `flatten()`.
public struct AnimationModifierNode: RenderNode {
    public let content: any RenderNode
    public let binding: NodeAnimationBinding

    public var layoutHash: Int { content.layoutHash }
    public var appearanceHash: Int { content.appearanceHash }
}

extension RenderNode {
    /// Plays `animation` once on this node's layer each time `trigger` changes while the item is
    /// on screen. The first trigger seen for an item is only recorded, so scrolling never plays it.
    ///
    /// Excluded from `layoutHash`/`appearanceHash`: a trigger change causes no relayout and no
    /// repaint. Like `.action(_:)`, it lives only on `NodeTable`, never in `LayoutCache`.
    public func animation(_ animation: NodeAnimation, trigger: Int) -> AnimationModifierNode {
        AnimationModifierNode(content: self, binding: NodeAnimationBinding(animation: animation, trigger: trigger))
    }
}
