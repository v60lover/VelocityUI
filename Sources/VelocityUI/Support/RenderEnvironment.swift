// RenderEnvironment.swift

#if canImport(UIKit)
import CoreGraphics
import Foundation

/// Composition root for all long-lived VelocityUI collaborators.
///
/// One instance per AsyncFeed, constructed once and injected downstream by initializer.
/// No component should reach outside its own init parameters to obtain a collaborator.
///
/// DI contracts enforced by the designated init:
/// - `imageActor.dimensionCache === dimensionCache` (same instance)
/// - `videoController.videoPreparation === videoPreparation` (same instance)
/// - `gifPlayback.gifActor === gifActor` (same instance)
public final class RenderEnvironment: Sendable {
    let textPool: TextMeasurementPool
    let layoutCache: LayoutCache
    let dimensionCache: DimensionCache
    let imageActor: ImageActor
    @_spi(Diagnostics) public let gifActor: GIFActor
    /// Main-actor GIF playback for this feed; one display link, fed by `mediaVisibilitySink`.
    let gifPlayback: GIFPlaybackDriver
    let videoController: VideoController
    let videoPreparation: VideoPreparationActor
    /// Main-actor owner of this feed's live layers (`LiveLayerNode`), fed by `mediaVisibilitySink`.
    let liveLayers: LiveLayerController
    /// Live `HostingNode` views: attach budget, parking and the one-build-per-frame commit.
    let hostedViews: HostedViewStore
    /// Plays `.animation(_:trigger:)` on node layers; remembers triggers across recycle.
    let nodeAnimations: NodeAnimationPlayer
    /// Rasters for `IconNode`s, drawn synchronously by cells on mount and on a glyph toggle.
    let iconRasters: IconRasterCache
    /// What `AsyncFeed.warmUp` warmed and how much of it was ready at mount.
    let warmUpLedger = WarmUpLedger()

    /// The working-range / LRU-bounded cache for inactive block bitmaps. A lock-guarded `final class`,
    /// not an actor — the MainActor bind/scroll path reads it synchronously, with zero `await`.
    let bitmapCache: BitmapCache

    /// Bytes held by this feed's inactive-bitmap cache.
    @_spi(Diagnostics) public var bitmapCacheBytes: Int { bitmapCache.currentByteTotal }

    /// Per-feed ownership for artifacts actively mounted by the scroll view. This deliberately
    /// has no hard eviction ceiling; `BitmapCache` owns only inactive, reusable entries.
    let visibleBlockStore: VisibleBlockStore

    /// Produces a fragment's first-paint image before its real image has decoded. Defaults to
    /// `DefaultPlaceholderRenderer` (thumbnail/BlurHash) — inject a different `PlaceholderRenderer`
    /// for a custom first-paint strategy.
    public let placeholderRenderer: any PlaceholderRenderer

    /// Fires after each successful async `RenderCell.applyContent` delivery, carrying which
    /// placeholder path it replaced. Routes benchmark/debug instrumentation through the composition
    /// root instead of `#if DEBUG` hooks on library types, which would compile into every consumer
    /// DEBUG build. `nil` in production. Never fires for the synchronous mount-time paint path.
    let contentDeliveryObserver: (@Sendable (RenderCell.ContentTransitionKind) -> Void)?

    /// Fires once per pipeline `Task` spawned by `FeedScrollView.notifyPipelineIfNeeded`, called
    /// synchronously on `@MainActor` at the spawn site — before the `Task` body runs — so a
    /// BenchmarkHost observer can attribute the event to the frame it was triggered in. `nil` in
    /// production.
    let pipelineTaskSpawnObserver: (@Sendable () -> Void)?

    /// Optional feed-local observer for cache and layer diagnostics. Events carry raster identity
    /// and accounting only; node text is never inspected or emitted.
    let rasterDiagnosticsObserver: RasterDiagnosticsObserver?

    /// Receives media mount / unmount / visibility changes from every scroll container of this
    /// feed. Defaults to `videoController`; inject a composite or a fake to observe or fan out.
    let mediaVisibilitySink: any MediaVisibilitySink

    /// Per-environment memory-warning and app-lifecycle listener; removed when this deinits.
    private let lifecycleObserver: MediaLifecycleObserver

    /// Bounded set of per-shelf inner rings, held only while a shelf is inside the outer prefetch
    /// window. Its resident cards feed the `BitmapCache` budget count.
    let shelfPool: ShelfWorkingRangePool

    /// Bounded `UIScrollView` surfaces for the shelves currently visible; a subset of `shelfPool`'s
    /// residents. Evicting a surface keeps the shelf's residency slot.
    let shelfSurfacePool: ShelfSurfacePool

    /// Designated init — all collaborators supplied by the caller. `nonisolated`, callable from any
    /// context — tests substituting a fake `ImageActor`/`VideoController` must use this instead of
    /// the `@MainActor` convenience init.
    ///
    /// Enforces two identity DI contracts at runtime: `imageActor.dimensionCache === dimensionCache`
    /// (separate instances break `classify()`'s hit contract) and
    /// `videoController.videoPreparation === videoPreparation` (must share one actor).
    init(
        textPool: TextMeasurementPool,
        layoutCache: LayoutCache,
        dimensionCache: DimensionCache,
        imageActor: ImageActor,
        gifActor: GIFActor,
        videoController: VideoController,
        videoPreparation: VideoPreparationActor,
        bitmapCache: BitmapCache,
        visibleBlockStore: VisibleBlockStore = .init(),
        placeholderRenderer: any PlaceholderRenderer = DefaultPlaceholderRenderer(),
        contentDeliveryObserver: (@Sendable (RenderCell.ContentTransitionKind) -> Void)? = nil,
        pipelineTaskSpawnObserver: (@Sendable () -> Void)? = nil,
        rasterDiagnosticsObserver: RasterDiagnosticsObserver? = nil,
        shelfPoolCapacity: Int = 6,
        shelfSurfacePoolCapacity: Int = 4,
        mediaVisibilitySink: (any MediaVisibilitySink)? = nil,
        notificationCenter: NotificationCenter = .default,
        evictionObserver: (@Sendable (MediaEvictionTarget) -> Void)? = nil,
        gifPlayback: GIFPlaybackDriver? = nil,
        liveLayers: LiveLayerController? = nil,
        hostedViews: HostedViewStore? = nil,
        nodeAnimations: NodeAnimationPlayer? = nil,
        iconRasters: IconRasterCache? = nil
    ) {
        let liveLayers = liveLayers ?? LiveLayerController()
        self.nodeAnimations = nodeAnimations ?? NodeAnimationPlayer()
        self.iconRasters = iconRasters ?? IconRasterCache()
        let gifPlayback = gifPlayback ?? GIFPlaybackDriver(gifActor: gifActor, notificationCenter: notificationCenter)
        precondition(
            gifPlayback.gifActor === gifActor,
            "RenderEnvironment: gifPlayback.gifActor must be the same instance as gifActor"
        )
        precondition(
            imageActor.dimensionCache === dimensionCache,
            "RenderEnvironment: imageActor.dimensionCache must be the same instance as dimensionCache — separate instances break the classify() hit contract"
        )
        precondition(
            videoController.videoPreparation === videoPreparation,
            "RenderEnvironment: videoController.videoPreparation must be the same instance as videoPreparation"
        )
        self.textPool = textPool
        self.layoutCache = layoutCache
        self.dimensionCache = dimensionCache
        self.imageActor = imageActor
        self.gifActor = gifActor
        self.gifPlayback = gifPlayback
        self.liveLayers = liveLayers
        self.hostedViews = hostedViews ?? HostedViewStore(notificationCenter: notificationCenter)
        self.videoController = videoController
        self.videoPreparation = videoPreparation
        self.bitmapCache = bitmapCache
        self.visibleBlockStore = visibleBlockStore
        self.placeholderRenderer = placeholderRenderer
        self.contentDeliveryObserver = contentDeliveryObserver
        self.pipelineTaskSpawnObserver = pipelineTaskSpawnObserver
        self.rasterDiagnosticsObserver = rasterDiagnosticsObserver
        bitmapCache.setRasterDiagnosticsObserver(rasterDiagnosticsObserver)
        let sink = mediaVisibilitySink ?? MediaSinkFanOut([videoController, gifPlayback, liveLayers])
        self.mediaVisibilitySink = sink
        self.lifecycleObserver = MediaLifecycleObserver(
            center: notificationCenter, sink: sink, gifActor: gifActor, videoPreparation: videoPreparation,
            imageActor: imageActor, bitmapCache: bitmapCache, evictionObserver: evictionObserver)
        self.shelfSurfacePool = ShelfSurfacePool(capacity: shelfSurfacePoolCapacity)
        self.shelfPool = ShelfWorkingRangePool(capacity: shelfPoolCapacity) {
            RenderPipeline(
                textPool: textPool, layoutCache: layoutCache, imageActor: imageActor,
                bitmapCache: bitmapCache,
                rasterDiagnosticsObserver: rasterDiagnosticsObserver,
                videoPosterPrefetcher: videoPreparation.posterPrefetcher
            )
        }
    }

    /// Convenience init for app use. `@MainActor` because `VideoController.init` is `@MainActor`
    /// — tests substituting a `FakeImageActor`/`FakeVideoController` must use the nonisolated
    /// designated init instead.
    ///
    /// Auto-wires: `session` into both `DimensionCache` and `ImageActor` (shared HTTP/2 connection
    /// pool); the same `DimensionCache` into `imageActor`; the same `VideoPreparationActor` into both
    /// `videoController` and `videoPreparation`; `session` and the device RAM-tier budget into a
    /// `GIFActor` when none is passed; a fresh `BitmapCache` at default budget —
    /// pass one explicitly to share it across a caller-managed graph.
    ///
    /// `notificationCenter` feeds the memory-warning and background/foreground listener.
    /// A feed's render environment for app use: pass one to every `AsyncFeed` that should share
    /// caches. The defaults suit a social feed; the parameters tune its budgets.
    ///
    /// - Parameters:
    ///   - session: Image, GIF and video poster downloads.
    ///   - maxAttached: Videos that may hold a player at once.
    ///   - decodeScaleCeiling: Highest pixel scale images are decoded at.
    ///   - placeholderRenderer: First paint before an image decodes.
    ///   - shelfPoolCapacity: Shelves warmed at once.
    ///   - hostedViewCapacity: Live `HostingNode` views at once.
    ///   - hostedViewParking: Off-screen `HostingNode` views kept for reuse.
    @MainActor
    public convenience init(
        session: URLSession = .shared,
        maxAttached: Int = 3,
        decodeScaleCeiling: CGFloat = 2.0,
        placeholderRenderer: any PlaceholderRenderer = DefaultPlaceholderRenderer(),
        shelfPoolCapacity: Int = 6,
        hostedViewCapacity: Int = 6,
        hostedViewParking: Int = 12
    ) {
        self.init(
            session: session, maxAttached: maxAttached, decodeScaleCeiling: decodeScaleCeiling,
            placeholderRenderer: placeholderRenderer, shelfPoolCapacity: shelfPoolCapacity,
            hostedViewCapacity: hostedViewCapacity, hostedViewParking: hostedViewParking,
            fullWiring: ())
    }

    /// The app init plus benchmark and debug observers.
    @MainActor
    @_spi(Diagnostics) public convenience init(
        diagnostics: RenderDiagnostics,
        session: URLSession = .shared,
        maxAttached: Int = 3,
        placeholderRenderer: any PlaceholderRenderer = DefaultPlaceholderRenderer(),
        hostedViewCapacity: Int = 6,
        hostedViewParking: Int = 12
    ) {
        self.init(
            session: session, maxAttached: maxAttached, placeholderRenderer: placeholderRenderer,
            contentDeliveryObserver: diagnostics.contentDelivery,
            pipelineTaskSpawnObserver: diagnostics.pipelineTaskSpawn,
            rasterDiagnosticsObserver: diagnostics.raster,
            mediaVisibilitySink: diagnostics.mediaVisibilitySink,
            evictionObserver: diagnostics.eviction,
            hostedViewCapacity: hostedViewCapacity, hostedViewParking: hostedViewParking,
            fullWiring: ())
    }

    @MainActor
    @_disfavoredOverload
    convenience init(
        textPool: TextMeasurementPool = .init(),
        layoutCache: LayoutCache = .init(),
        session: URLSession = .shared,
        gifActor: GIFActor? = nil,
        maxAttached: Int = 3,
        decodeScaleCeiling: CGFloat = 2.0,
        bitmapCache: BitmapCache = .init(),
        visibleBlockStore: VisibleBlockStore = .init(),
        placeholderRenderer: any PlaceholderRenderer = DefaultPlaceholderRenderer(),
        contentDeliveryObserver: (@Sendable (RenderCell.ContentTransitionKind) -> Void)? = nil,
        pipelineTaskSpawnObserver: (@Sendable () -> Void)? = nil,
        rasterDiagnosticsObserver: RasterDiagnosticsObserver? = nil,
        shelfPoolCapacity: Int = 6,
        shelfSurfacePoolCapacity: Int = 4,
        mediaVisibilitySink: (any MediaVisibilitySink)? = nil,
        notificationCenter: NotificationCenter = .default,
        evictionObserver: (@Sendable (MediaEvictionTarget) -> Void)? = nil,
        hostedViewCapacity: Int = 6,
        hostedViewParking: Int = 12,
        fullWiring: Void = ()
    ) {
        let dc = DimensionCache(session: session)
        let videoPrep = VideoPreparationActor(dimensionCache: dc, session: session)
        self.init(
            textPool: textPool,
            layoutCache: layoutCache,
            dimensionCache: dc,
            imageActor: ImageActor(
                session: session, dimensionCache: dc, decodeScaleCeiling: decodeScaleCeiling,
                diagnosticsObserver: rasterDiagnosticsObserver
            ),
            gifActor: gifActor ?? GIFActor(
                session: session, budget: .forPhysicalMemory(ProcessInfo.processInfo.physicalMemory)),
            videoController: VideoController(
                videoPreparation: videoPrep, maxAttached: maxAttached, notificationCenter: notificationCenter),
            videoPreparation: videoPrep,
            bitmapCache: bitmapCache,
            visibleBlockStore: visibleBlockStore,
            placeholderRenderer: placeholderRenderer,
            contentDeliveryObserver: contentDeliveryObserver,
            pipelineTaskSpawnObserver: pipelineTaskSpawnObserver,
            rasterDiagnosticsObserver: rasterDiagnosticsObserver,
            shelfPoolCapacity: shelfPoolCapacity,
            shelfSurfacePoolCapacity: shelfSurfacePoolCapacity,
            mediaVisibilitySink: mediaVisibilitySink,
            notificationCenter: notificationCenter,
            evictionObserver: evictionObserver,
            hostedViews: HostedViewStore(
                capacity: hostedViewCapacity, parkingCapacity: hostedViewParking,
                notificationCenter: notificationCenter)
        )
    }
}
#endif
