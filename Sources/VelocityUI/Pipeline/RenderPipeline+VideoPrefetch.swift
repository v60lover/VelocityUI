// RenderPipeline+VideoPrefetch.swift

#if canImport(UIKit)
import CoreGraphics

/// Warms a video ahead of mount: (descriptor, target size, scale). Wired to the preparation
/// actor, which downloads the file and, with no `posterURL`, generates the first-frame poster.
public typealias VideoPosterPrefetcher = @Sendable (VideoDescriptor, CGSize, CGFloat) async -> Void

extension RenderPipeline {
    /// Warms a `.video` fragment ahead of mount: the `posterURL` image through `ImageActor`, and
    /// the file download (plus the generated poster when there is no `posterURL`) through
    /// `generator`. Poster keys match `MediaDispatcher.cachedPoster`, so the mount lookup hits.
    static func videoPosterPrefetch(
        _ video: VideoDescriptor, targetSize: CGSize, scale: CGFloat, priority: DecodePriority,
        imageActor: ImageActor, generator: VideoPosterPrefetcher?
    ) -> Task<Void, Never>? {
        let posterURL = video.posterURL
        let warmsFile = video.url != nil && generator != nil
        guard posterURL != nil || warmsFile else { return nil }
        let mode = VContentMode(rawValue: video.contentMode) ?? .fit
        let radius = video.cornerRadius
        return Task {
            async let poster: Void = {
                guard let posterURL else { return }
                await imageActor.prefetch(
                    for: posterURL, targetSize: targetSize, contentMode: mode,
                    cornerRadius: radius, scale: scale, priority: priority)
            }()
            if warmsFile, let generator { await generator(video, targetSize, scale) }
            await poster
        }
    }
}

extension VideoPreparationActor {
    /// The pipeline-facing poster warmer for this actor.
    nonisolated var posterPrefetcher: VideoPosterPrefetcher {
        { [weak self] video, size, scale in
            guard let self, let url = video.url else { return }
            await self.prefetchFile(for: url)
            guard video.posterURL == nil else { return }
            await self.prefetchPoster(
                for: url, targetSize: size, scale: scale,
                contentMode: VContentMode(rawValue: video.contentMode) ?? .fit,
                cornerRadius: video.cornerRadius)
        }
    }
}
#endif
