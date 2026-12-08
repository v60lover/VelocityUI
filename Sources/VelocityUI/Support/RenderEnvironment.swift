// RenderEnvironment.swift

#if canImport(UIKit)
import CoreGraphics
import Foundation
import SwaTex
import SwaTexRender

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
    public let textPool: TextMeasurementPool
    public let layoutCache: LayoutCache
    public let dimensionCache: DimensionCache
    public let imageActor: ImageActor
    public let gifActor: GIFActor
    /// Main-actor GIF playback for this feed; one display link, fed by `mediaVisibilitySink`.
    public let gifPlayback: GIFPlaybackDriver
    public let videoController: VideoController
    public let videoPreparation: VideoPreparationActor

    /// The working-range / LRU-bounded cache for inactive block bitmaps. A lock-guarded `final class`,
    /// not an actor — the MainActor bind/scroll path reads it synchronously, with zero `await`.
    public let bitmapCache: BitmapCache

    /// Per-feed ownership for artifacts actively mounted by the scroll view. This deliberately
    /// has no hard eviction ceiling; `BitmapCache` owns only inactive, reusable entries.
    public let visibleBlockStore: VisibleBlockStore

    /// Produces a fragment's first-paint image before its real image has decoded. Defaults to
    /// `DefaultPlaceholderRenderer` (thumbnail/BlurHash) — inject a different `PlaceholderRenderer`
    /// for a custom first-paint strategy.
    public let placeholderRenderer: any PlaceholderRenderer

    /// Fires after each successful async `RenderCell.applyContent` delivery, carrying which
    /// placeholder path it replaced. Routes benchmark/debug instrumentation through the composition
    /// root instead of `#if DEBUG` hooks on library types, which would compile into every consumer
    /// DEBUG build. `nil` in production. Never fires for the synchronous mount-time paint path.
    public let contentDeliveryObserver: (@Sendable (RenderCell.ContentTransitionKind) -> Void)?

    /// Fires once per pipeline `Task` spawned by `FeedScrollView.notifyPipelineIfNeeded`, called
    /// synchronously on `@MainActor` at the spawn site — before the `Task` body runs — so a
    /// BenchmarkHost observer can attribute the event to the frame it was triggered in. `nil` in
    /// production.
    public let pipelineTaskSpawnObserver: (@Sendable () -> Void)?

    /// Fires once per code-block body that `RenderPipeline` tokenizes (tree-sitter) and
    /// rasterizes from scratch — both on a genuine cache miss (first paint, cold path) and on a
    /// `LayoutCache`-hit boundary that couldn't reuse an already-committed `bitmapCache`
    /// raster (evicted, or drawn under a stale raster identity). Does NOT fire when a cache-hit
    /// boundary successfully reuses a committed raster. Production-safe
    /// counterpart to an XCTest-only counter, mirroring `pipelineTaskSpawnObserver` — lets
    /// BenchmarkHost attribute the event without a test-only compilation guard. `nil` in
    /// production.
    public let codeBodyRetokenizeObserver: (@Sendable () -> Void)?

    /// Optional feed-local observer for cache and layer diagnostics. Events carry raster identity
    /// and accounting only; node text is never inspected or emitted.
    public let rasterDiagnosticsObserver: RasterDiagnosticsObserver?

    /// Compiled-grammar LRU + active theme for syntax-highlighted code blocks.
    /// No shared-identity contract with another collaborator, so it defaults freely in both inits.
    public let highlightRegistry: HighlightRegistry

    /// Parsed + laid-out LaTeX formula cache (VelocityUI-gojy.6), consumed by gojy.3's math
    /// rasterizer via `SwaTexEngine.displayList(for:cache:)`. No shared-identity contract with
    /// another collaborator, so it defaults freely in both inits — mirrors `highlightRegistry`.
    public let formulaCache: FormulaCache

    /// Bundled KaTeX font/glyph cache backing `DisplayListRenderer.draw`'s CoreText glyph runs.
    /// Long-lived on purpose -- constructing a fresh one per rasterize call would lose its
    /// font/glyph caches across every formula and every scroll. No shared-identity DI contract
    /// with another collaborator, so it defaults freely in both inits — mirrors `formulaCache`.
    public let mathFontProvider: KaTeXFontProvider

    /// Receives media mount / unmount / visibility changes from every scroll container of this
    /// feed. Defaults to `videoController`; inject a composite or a fake to observe or fan out.
    public let mediaVisibilitySink: any MediaVisibilitySink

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
    public init(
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
        codeBodyRetokenizeObserver: (@Sendable () -> Void)? = nil,
        rasterDiagnosticsObserver: RasterDiagnosticsObserver? = nil,
        highlightRegistry: HighlightRegistry = .init(),
        formulaCache: FormulaCache = .init(),
        mathFontProvider: KaTeXFontProvider = .init(),
        shelfPoolCapacity: Int = 6,
        shelfSurfacePoolCapacity: Int = 4,
        mediaVisibilitySink: (any MediaVisibilitySink)? = nil,
        notificationCenter: NotificationCenter = .default,
        evictionObserver: (@Sendable (MediaEvictionTarget) -> Void)? = nil,
        gifPlayback: GIFPlaybackDriver? = nil
    ) {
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
        self.videoController = videoController
        self.videoPreparation = videoPreparation
        self.bitmapCache = bitmapCache
        self.visibleBlockStore = visibleBlockStore
        self.placeholderRenderer = placeholderRenderer
        self.contentDeliveryObserver = contentDeliveryObserver
        self.pipelineTaskSpawnObserver = pipelineTaskSpawnObserver
        self.codeBodyRetokenizeObserver = codeBodyRetokenizeObserver
        self.rasterDiagnosticsObserver = rasterDiagnosticsObserver
        bitmapCache.setRasterDiagnosticsObserver(rasterDiagnosticsObserver)
        self.highlightRegistry = highlightRegistry
        self.formulaCache = formulaCache
        self.mathFontProvider = mathFontProvider
        let sink = mediaVisibilitySink ?? MediaSinkFanOut([videoController, gifPlayback])
        self.mediaVisibilitySink = sink
        self.lifecycleObserver = MediaLifecycleObserver(
            center: notificationCenter, sink: sink, gifActor: gifActor, videoPreparation: videoPreparation,
            imageActor: imageActor, bitmapCache: bitmapCache, evictionObserver: evictionObserver)
        self.shelfSurfacePool = ShelfSurfacePool(capacity: shelfSurfacePoolCapacity)
        self.shelfPool = ShelfWorkingRangePool(capacity: shelfPoolCapacity) {
            RenderPipeline(
                textPool: textPool, layoutCache: layoutCache, imageActor: imageActor,
                bitmapCache: bitmapCache, highlightRegistry: highlightRegistry,
                formulaCache: formulaCache, mathFontProvider: mathFontProvider,
                codeBodyRetokenizeObserver: codeBodyRetokenizeObserver,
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
    @MainActor
    public convenience init(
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
        codeBodyRetokenizeObserver: (@Sendable () -> Void)? = nil,
        rasterDiagnosticsObserver: RasterDiagnosticsObserver? = nil,
        highlightRegistry: HighlightRegistry = .init(),
        formulaCache: FormulaCache = .init(),
        mathFontProvider: KaTeXFontProvider = .init(),
        shelfPoolCapacity: Int = 6,
        shelfSurfacePoolCapacity: Int = 4,
        mediaVisibilitySink: (any MediaVisibilitySink)? = nil,
        notificationCenter: NotificationCenter = .default,
        evictionObserver: (@Sendable (MediaEvictionTarget) -> Void)? = nil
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
            codeBodyRetokenizeObserver: codeBodyRetokenizeObserver,
            rasterDiagnosticsObserver: rasterDiagnosticsObserver,
            highlightRegistry: highlightRegistry,
            formulaCache: formulaCache,
            mathFontProvider: mathFontProvider,
            shelfPoolCapacity: shelfPoolCapacity,
            shelfSurfacePoolCapacity: shelfSurfacePoolCapacity,
            mediaVisibilitySink: mediaVisibilitySink,
            notificationCenter: notificationCenter,
            evictionObserver: evictionObserver
        )
    }
}
#endif
