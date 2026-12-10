// RenderCell+ZOrder.swift

#if canImport(UIKit)
import QuartzCore

extension RenderCell {
    /// Stacks fragment layers in fragment order (later fragments on top). Layers are reused by
    /// identity across recycles and appended when new, so creation order alone can put a fresh
    /// background above reused text. Steady state is one compare per fragment and no writes.
    func enforceFragmentZOrder(_ fragments: [Fragment]) {
        guard let current = contentLayer.sublayers else { return }
        var position = 0
        var previous: CALayer?
        var inOrder = true
        for fragment in fragments {
            guard let layer = sublayers[layerIdentity(for: fragment)], layer !== previous else { continue }
            previous = layer
            if position >= current.count || current[position] !== layer { inOrder = false; break }
            position += 1
        }
        guard !inOrder else { return }

        position = 0
        previous = nil
        for fragment in fragments {
            guard let layer = sublayers[layerIdentity(for: fragment)], layer !== previous else { continue }
            previous = layer
            let count = contentLayer.sublayers?.count ?? 0
            contentLayer.insertSublayer(layer, at: UInt32(min(position, max(0, count - 1))))
            position += 1
        }
    }
}
#endif
