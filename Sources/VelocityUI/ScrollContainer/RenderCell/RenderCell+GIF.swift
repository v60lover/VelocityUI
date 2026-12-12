// RenderCell+GIF.swift

#if canImport(UIKit)
import UIKit

extension RenderCell {
    /// Creates or updates the host of a `.gif` fragment inside its sublayer. First paint is the
    /// thumbnail/BlurHash placeholder; frames arrive once the visibility pass registers the host.
    func applyGIFHost(for fragment: Fragment, descriptor: GIFDescriptor, container: CALayer, firstFrame: CGImage? = nil) {
        let host: GIFCellHost
        if let existing = gifHosts[fragment.id], existing.container === container {
            host = existing
        } else {
            dropGIFHost(fragment.id)
            host = GIFCellHost(container: container, descriptor: descriptor)
            gifHosts[fragment.id] = host
        }
        host.update(descriptor: descriptor, size: fragment.frame.size)
        if !host.hasContents, let firstFrame {
            host.setPoster(firstFrame)
        } else if !host.hasContents, let poster = mediaPlaceholder(
            thumbnailData: descriptor.thumbnailData, blurHash: descriptor.blurHash,
            cornerRadius: descriptor.cornerRadius, size: fragment.frame.size) {
            host.setPoster(poster)
        }
    }

    /// Keeps the driver's registration in step with this cell's host. Called from the visibility
    /// pass with the exact `key` the tracker reports under. Fire-and-forget: never awaits.
    func syncGIFRegistration(nodeIndex: Int, key: BlockKey, scale: CGFloat) {
        guard let driver = gifPlayback, let host = gifHosts[nodeIndex] else { return }
        guard host.needsRegister || host.registeredKey != key || !driver.isRegistered(key, host: host) else { return }
        if let old = host.registeredKey, old != key { driver.unregister(key: old) }
        host.registeredKey = key
        host.needsRegister = false
        driver.register(key: key, descriptor: host.descriptor, size: host.size, scale: scale, host: host)
    }

    /// Unregisters every host; the shown frame stays for a same-item rebind.
    func releaseGIFHosts() {
        for host in gifHosts.values { unregister(host) }
    }

    /// Cross-item rebind: also drops the previous item's frame.
    func resetGIFHostsForNewItem() {
        for host in gifHosts.values {
            unregister(host)
            host.clearFrame()
        }
    }

    func dropGIFHost(_ fragmentID: Int) {
        guard let host = gifHosts.removeValue(forKey: fragmentID) else { return }
        unregister(host)
        host.removeLayers()
    }

    /// Drops the host of a fragment id that no longer carries a `.gif`.
    func dropStaleGIFHost(for fragment: Fragment) {
        guard !gifHosts.isEmpty else { return }
        if case .gif = fragment.content { return }
        dropGIFHost(fragment.id)
    }

    private func unregister(_ host: GIFCellHost) {
        if let key = host.registeredKey { gifPlayback?.unregister(key: key) }
        host.registeredKey = nil
        host.needsRegister = true
    }
}
#endif
