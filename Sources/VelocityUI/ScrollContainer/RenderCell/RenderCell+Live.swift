// RenderCell+Live.swift

#if canImport(UIKit)
import UIKit

extension RenderCell {
    /// Creates or updates the host of a `.live` fragment inside its sublayer.
    func applyLiveHost(for fragment: Fragment, descriptor: LiveLayerDescriptor, container: CALayer) {
        let host: LiveCellHost
        if let existing = liveHosts[fragment.id], existing.container === container {
            host = existing
        } else {
            dropLiveHost(fragment.id)
            host = LiveCellHost(container: container, descriptor: descriptor)
            liveHosts[fragment.id] = host
        }
        host.update(descriptor: descriptor, size: fragment.frame.size)
    }

    /// Paints the resting poster and keeps the controller's registration in step with this cell's
    /// host. Called from the visibility pass with the exact `key` the tracker reports under.
    /// Never awaits: a missing poster is drawn off main and lands later.
    ///
    /// `descriptor` comes from the current `NodeTable`, not from the cell's fragments: fragments
    /// can be a `LayoutCache` hit measured before a trigger change, and an old trigger replays.
    func syncLiveRegistration(nodeIndex: Int, key: BlockKey, descriptor: LiveLayerDescriptor?, scale: CGFloat) {
        guard let controller = liveLayers, let host = liveHosts[nodeIndex] else { return }
        if let descriptor { host.update(descriptor: descriptor, size: host.size) }
        let posterKey = LivePosterCache.key(for: host.descriptor, scale: scale)
        if posterKey != host.posterKey {
            host.expectPoster(posterKey)
            controller.posters.request(posterKey, descriptor: host.descriptor, scale: scale) { [weak host] image in
                host?.setPoster(image, for: posterKey)
            }
        }
        guard host.needsRegister || host.registeredKey != key || !controller.isRegistered(key, host: host) else { return }
        if let old = host.registeredKey, old != key { controller.unregister(key: old) }
        host.registeredKey = key
        host.needsRegister = false
        controller.register(key: key, descriptor: host.descriptor, host: host)
    }

    /// Unregisters every host; the poster stays for a same-item rebind.
    func releaseLiveHosts() {
        for host in liveHosts.values { unregister(host) }
    }

    /// Cross-item rebind: also drops the previous item's poster.
    func resetLiveHostsForNewItem() {
        for host in liveHosts.values {
            unregister(host)
            host.resetForNewItem()
        }
    }

    func dropLiveHost(_ fragmentID: Int) {
        guard let host = liveHosts.removeValue(forKey: fragmentID) else { return }
        unregister(host)
        host.removeLayers()
    }

    /// Drops the host of a fragment id that no longer carries a `.live`.
    func dropStaleLiveHost(for fragment: Fragment) {
        guard !liveHosts.isEmpty else { return }
        if case .live = fragment.content { return }
        dropLiveHost(fragment.id)
    }

    private func unregister(_ host: LiveCellHost) {
        if let key = host.registeredKey { liveLayers?.unregister(key: key) }
        host.registeredKey = nil
        host.needsRegister = true
    }
}
#endif
