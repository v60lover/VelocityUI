// VideoPreparationActor+Files.swift

#if canImport(UIKit)
import AVFoundation
import Foundation

extension VideoPreparationActor {
    /// Downloads the video file ahead of playback, like an image prefetch. Concurrent calls for
    /// one URL share a download. Once the file lands, a prepared remote asset is dropped so the
    /// next `prepare` returns the local copy.
    public func prefetchFile(for url: URL) async {
        guard !url.isFileURL, files.localURL(for: url) == nil else { return }
        let task: Task<Void, Never>
        if let existing = fileInFlight[url] {
            task = existing
        } else {
            let store = files
            task = Task { await store.download(url) }
            fileInFlight[url] = task
        }
        await task.value
        if fileInFlight[url] == task { fileInFlight[url] = nil }
        if let local = files.localURL(for: url), let asset = assets[url], asset.url != local {
            assets[url] = nil
            lruOrder.removeAll { $0 == url }
        }
    }

    /// The URL to open: the cached local file when there is one, else `url` itself.
    nonisolated func playableURL(for url: URL) -> URL {
        files.localURL(for: url) ?? url
    }
}
#endif
