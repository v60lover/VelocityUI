// RenderCell+NodeAnimation.swift

#if canImport(UIKit)
import UIKit

extension RenderCell {
    static let nodeAnimationKey = "velocityui.nodeAnimation"

    /// Adds `animation` to the existing layer of node `nodeIndex`, replacing one still in flight.
    /// Returns false when the node has no layer (not laid out yet, or its block was released).
    @discardableResult
    func playNodeAnimation(_ animation: NodeAnimation, nodeIndex: Int) -> Bool {
        guard let identity = layerIdentityByFragmentID[nodeIndex], let layer = sublayers[identity] else { return false }
        layer.add(Self.makeKeyframeAnimation(animation), forKey: Self.nodeAnimationKey)
        return true
    }

    /// Stops every node animation, so a recycled layer never carries one onto another item.
    func cancelNodeAnimations() {
        for layer in sublayers.values { layer.removeAnimation(forKey: Self.nodeAnimationKey) }
    }

    /// Not kept on the layer when it ends: the model value is the resting state.
    static func makeKeyframeAnimation(_ animation: NodeAnimation) -> CAKeyframeAnimation {
        let keyframes = CAKeyframeAnimation(keyPath: animation.property.keyPath)
        keyframes.values = animation.values
        keyframes.keyTimes = animation.keyTimes?.map { NSNumber(value: $0) }
        keyframes.duration = animation.duration
        keyframes.timingFunctions = Array(
            repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: animation.values.count - 1)
        keyframes.isRemovedOnCompletion = true
        return keyframes
    }
}
#endif
