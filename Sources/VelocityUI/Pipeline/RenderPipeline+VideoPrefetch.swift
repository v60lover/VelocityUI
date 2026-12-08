// RenderPipeline+VideoPrefetch.swift

#if canImport(UIKit)
import CoreGraphics

/// Generates and caches a video's first-frame poster: (descriptor, target size, scale).
/// Wired to `VideoPreparationActor.prefetchPoster` where video is available.
public typealias VideoPosterPrefetcher = @Sendable (VideoDescriptor, CGSize, CGFloat) async -> Void

extension RenderPipeline {
    /// Warms a `.video` fragment's poster ahead of mount, so the cell's first paint is the
    /// poster and not an empty box: `posterURL` through `ImageActor`, else the generated first
    /// frame. Keys match `MediaDispatcher.cachedPoster`, so the mount-time lookup hits.
    static func videoPosterPrefetch(
        _ video: VideoDescriptor, targetSize: CGSize, scale: CGFloat, priority: DecodePriority,
        imageActor: ImageActor, generator: VideoPosterPrefetcher?
    ) -> Task<Void, Never>? {
        if let posterURL = video.posterURL {
            let mode = VContentMode(rawValue: video.contentMode) ?? .fit
            let radius = video.cornerRadius
            return Task {
                await imageActor.prefetch(
                    for: posterURL, targetSize: targetSize, contentMode: mode,
                    cornerRadius: radius, scale: scale, priority: priority)
            }
        }
        guard video.url != nil, let generator else { return nil }
        return Task { await generator(video, targetSize, scale) }
    }
}

extension VideoPreparationActor {
    /// The pipeline-facing poster warmer for this actor.
    nonisolated var posterPrefetcher: VideoPosterPrefetcher {
        { [weak self] video, size, scale in
            guard let self, let url = video.url else { return }
            await self.prefetchPoster(
                for: url, targetSize: size, scale: scale,
                contentMode: VContentMode(rawValue: video.contentMode) ?? .fit,
                cornerRadius: video.cornerRadius)
        }
    }
}
#endif
