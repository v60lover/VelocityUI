// RenderCell+Video.swift

#if canImport(UIKit)
import UIKit

extension RenderCell {
    /// Creates or updates the host of a `.video` fragment inside its sublayer. The first paint is
    /// the synchronous poster if there is one, else the thumbnail/BlurHash placeholder.
    func applyVideoHost(for fragment: Fragment, descriptor: VideoDescriptor, container: CALayer, poster: CGImage?) {
        let host: VideoCellHost
        if let existing = videoHosts[fragment.id], existing.container === container {
            host = existing
            if host.needsReregister(for: descriptor) { host.registeredKey = nil }
        } else {
            dropVideoHost(fragment.id)
            host = VideoCellHost(container: container, descriptor: descriptor)
            videoHosts[fragment.id] = host
        }
        host.update(descriptor: descriptor, size: fragment.frame.size)
        if let poster {
            host.setPoster(poster)
        } else if !host.hasPoster, let placeholder = mediaPlaceholder(
            thumbnailData: descriptor.thumbnailData, blurHash: descriptor.blurHash,
            cornerRadius: descriptor.cornerRadius, size: fragment.frame.size) {
            host.setPoster(placeholder)
        }
    }

    /// Delivers a fetched poster. Rejected when the cell now shows another item.
    @discardableResult
    func applyPoster(id: Int, image: CGImage, for itemID: AnyHashable) -> Bool {
        if let currentID = currentItemID, currentID != itemID {
            RenderCell._privacyGuardFiredCount += 1
            return false
        }
        guard let host = videoHosts[id] else { return false }
        host.setPoster(image)
        return true
    }

    /// Keeps the controller's registration in step with this cell's host. Called from the
    /// visibility pass with the exact `key` the tracker reports under. `distance` is the gap in
    /// points to the visible area; it lets the controller attach a player before the video shows.
    func syncVideoRegistration(nodeIndex: Int, key: BlockKey, scale: CGFloat, distance: CGFloat? = nil) {
        guard let controller = videoController, let host = videoHosts[nodeIndex] else { return }
        if host.registeredKey != key || !controller.isRegistered(key, host: host) {
            if let old = host.registeredKey, old != key { controller.unregister(key: old) }
            host.registeredKey = key
            let size = host.size
            controller.register(
                key: key, descriptor: host.descriptor,
                pixelSize: CGSize(width: size.width * scale, height: size.height * scale), host: host)
        }
        if let distance { controller.updateDistance(key: key, distance: distance) }
    }

    /// Unregisters every host and shows its poster again; poster pixels stay for a same-item rebind.
    func releaseVideoHosts() {
        for host in videoHosts.values { unregisterAndRelease(host) }
    }

    /// Cross-item rebind: also drops the previous item's poster.
    func resetVideoHostsForNewItem() {
        for host in videoHosts.values {
            unregisterAndRelease(host)
            host.resetForNewItem()
        }
    }

    func dropVideoHost(_ fragmentID: Int) {
        guard let host = videoHosts.removeValue(forKey: fragmentID) else { return }
        unregisterAndRelease(host)
        host.removeLayers()
    }

    /// Drops the host of a fragment id that no longer carries a `.video`.
    func dropStaleVideoHost(for fragment: Fragment) {
        guard !videoHosts.isEmpty else { return }
        if case .video = fragment.content { return }
        dropVideoHost(fragment.id)
    }

    private func unregisterAndRelease(_ host: VideoCellHost) {
        if let key = host.registeredKey { videoController?.unregister(key: key) }
        host.registeredKey = nil
        host.releasePlayer()
    }

    /// Thumbnail first, then BlurHash; nil leaves the slot background showing. Shared with GIF hosts.
    func mediaPlaceholder(thumbnailData: Data?, blurHash: String?, cornerRadius: CGFloat, size: CGSize) -> CGImage? {
        if let data = thumbnailData,
           let image = placeholderRenderer.render(.thumbnail(data), targetSize: size, cornerRadius: cornerRadius) {
            return image
        }
        if let hash = blurHash {
            return placeholderRenderer.render(.blurHash(hash), targetSize: size, cornerRadius: cornerRadius)
        }
        return nil
    }
}
#endif
