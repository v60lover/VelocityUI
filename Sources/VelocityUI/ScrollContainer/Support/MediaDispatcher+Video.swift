// MediaDispatcher+Video.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

extension MediaDispatcher {
    /// Poster paint source order: `posterURL` through `ImageActor`, then a generated first frame.
    /// (Thumbnail/BlurHash is the synchronous first paint, applied by the cell.)
    func cachedPoster(for descriptor: VideoDescriptor, targetSize: CGSize, scale: CGFloat) -> CGImage? {
        let mode = VContentMode(rawValue: descriptor.contentMode) ?? .fit
        if let posterURL = descriptor.posterURL,
           let image = imageActor.cachedImage(
               for: posterURL, targetSize: targetSize, contentMode: mode,
               cornerRadius: descriptor.cornerRadius, scale: scale) {
            return image
        }
        guard let url = descriptor.url else { return nil }
        return videoPreparation?.cachedPoster(
            for: url, targetSize: targetSize, scale: scale, contentMode: mode, cornerRadius: descriptor.cornerRadius)
    }

    /// Fire-and-forget: one Task fetches the poster, another warms the asset. Both are owned by
    /// the cell's handles, so a recycle cancels them.
    func spawnVideoFetches(
        for cell: RenderCell, fragment: Fragment, descriptor: VideoDescriptor,
        itemID: AnyHashable, scale: CGFloat, hasSyncPoster: Bool
    ) {
        guard let url = descriptor.url else { return }
        let fragmentID = fragment.id
        if !hasSyncPoster {
            let imageActor = self.imageActor
            let preparation = videoPreparation
            let size = fragment.frame.size
            let mode = VContentMode(rawValue: descriptor.contentMode) ?? .fit
            let radius = descriptor.cornerRadius
            let posterURL = descriptor.posterURL
            let task = Task { [weak cell] in
                var image: CGImage?
                if let posterURL {
                    image = await imageActor.image(
                        for: posterURL, targetSize: size, contentMode: mode, cornerRadius: radius, scale: scale)
                }
                if image == nil, !Task.isCancelled, let preparation {
                    image = await preparation.poster(
                        for: url, targetSize: size, scale: scale, contentMode: mode, cornerRadius: radius)
                }
                guard let image, !Task.isCancelled else { return }
                cell?.applyPoster(id: fragmentID, image: image, for: itemID)
            }
            cell.addMediaHandle(MediaHandle(task: task), for: fragmentID)
        }
        if let preparation = videoPreparation {
            let task = Task { _ = await preparation.prepare(url: url) }
            cell.addMediaHandle(MediaHandle(task: task), for: fragmentID)
        }
    }
}
#endif
