// MediaLifecycleObserver.swift

#if canImport(UIKit)
import UIKit

/// One per `RenderEnvironment`. Listens for memory warning and app background/foreground on the
/// injected center and fans out to this environment's collaborators only. Observers are removed
/// on deinit, so a released environment stops reacting.
final class MediaLifecycleObserver: Sendable {
    private final class Targets: Sendable {
        let sink: any MediaVisibilitySink
        let gifActor: GIFActor
        let videoPreparation: VideoPreparationActor
        let imageActor: ImageActor
        let bitmapCache: BitmapCache
        let evictionObserver: (@Sendable (MediaEvictionTarget) -> Void)?

        init(
            sink: any MediaVisibilitySink, gifActor: GIFActor, videoPreparation: VideoPreparationActor,
            imageActor: ImageActor, bitmapCache: BitmapCache,
            evictionObserver: (@Sendable (MediaEvictionTarget) -> Void)?
        ) {
            self.sink = sink
            self.gifActor = gifActor
            self.videoPreparation = videoPreparation
            self.imageActor = imageActor
            self.bitmapCache = bitmapCache
            self.evictionObserver = evictionObserver
        }

        func memoryWarning() {
            onMain { $0.sink.mediaDidReceiveMemoryWarning() }
            imageActor.evictAll()
            evictionObserver?(.imageActor)
            bitmapCache.handleMemoryPressure()
            evictionObserver?(.bitmapCache)
            Task { [gifActor, videoPreparation, evictionObserver] in
                await gifActor.evictAll()
                evictionObserver?(.gifActor)
                await videoPreparation.evictAll()
                evictionObserver?(.videoPreparation)
            }
        }

        /// Runs inline when already on main (synchronous delivery for the poster), else hops.
        func onMain(_ body: @escaping @MainActor @Sendable (Targets) -> Void) {
            if Thread.isMainThread {
                MainActor.assumeIsolated { body(self) }
            } else {
                Task { @MainActor in body(self) }
            }
        }
    }

    // Written once in init, read only in deinit.
    nonisolated(unsafe) private let tokens: [NSObjectProtocol]
    private let center: NotificationCenter

    init(
        center: NotificationCenter,
        sink: any MediaVisibilitySink,
        gifActor: GIFActor,
        videoPreparation: VideoPreparationActor,
        imageActor: ImageActor,
        bitmapCache: BitmapCache,
        evictionObserver: (@Sendable (MediaEvictionTarget) -> Void)?
    ) {
        let targets = Targets(
            sink: sink, gifActor: gifActor, videoPreparation: videoPreparation,
            imageActor: imageActor, bitmapCache: bitmapCache, evictionObserver: evictionObserver)
        self.center = center
        tokens = [
            center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { _ in
                targets.memoryWarning()
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in
                targets.onMain { $0.sink.mediaAppDidEnterBackground() }
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { _ in
                targets.onMain { $0.sink.mediaAppWillEnterForeground() }
            },
        ]
    }

    deinit {
        for token in tokens { center.removeObserver(token) }
    }
}
#endif
