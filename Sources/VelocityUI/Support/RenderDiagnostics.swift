// RenderDiagnostics.swift

#if canImport(UIKit)
import Foundation

/// Which placeholder an async image delivery replaced.
@_spi(Diagnostics) public enum CellContentTransition: Sendable, Equatable {
    case fromGrayPlaceholder
    case fromThumbnailPlaceholder
}

/// Benchmark and debug observers for one `RenderEnvironment`; not meant for app code.
@_spi(Diagnostics) public struct RenderDiagnostics: Sendable {
    public var contentDelivery: (@Sendable (CellContentTransition) -> Void)?
    public var pipelineTaskSpawn: (@Sendable () -> Void)?
    public var raster: RasterDiagnosticsObserver?
    public var mediaVisibilitySink: (any MediaVisibilitySink)?
    public var eviction: (@Sendable (MediaEvictionTarget) -> Void)?

    public init(
        contentDelivery: (@Sendable (CellContentTransition) -> Void)? = nil,
        pipelineTaskSpawn: (@Sendable () -> Void)? = nil,
        raster: RasterDiagnosticsObserver? = nil,
        mediaVisibilitySink: (any MediaVisibilitySink)? = nil,
        eviction: (@Sendable (MediaEvictionTarget) -> Void)? = nil
    ) {
        self.contentDelivery = contentDelivery
        self.pipelineTaskSpawn = pipelineTaskSpawn
        self.raster = raster
        self.mediaVisibilitySink = mediaVisibilitySink
        self.eviction = eviction
    }
}
#endif
