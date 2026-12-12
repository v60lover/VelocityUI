// RasterDiagnostics.swift

import Foundation

/// The raster content category used by `RasterDiagnosticsEvent`.
@_spi(Diagnostics) public enum RasterDiagnosticFragmentKind: String, Sendable {
    case text
}

/// A feed-scoped diagnostic emitted while raster artifacts are looked up, restored, evicted, or
/// fail to paint. Repair `candidateKeys` are every raster-required fragment in scheduled items,
/// not a per-key miss set. Events contain only cache identity and accounting data, never node text.
@_spi(Diagnostics) public enum RasterDiagnosticsEvent: Sendable {
    case rasterMiss(
        key: BlockKey,
        kind: RasterDiagnosticFragmentKind,
        inVisibleStore: Bool,
        inBitmapCache: Bool
    )
    case repairStarted(indices: [Int], candidateKeys: [BlockKey])
    case repairFinished(
        indices: [Int],
        candidateKeys: [BlockKey],
        storedKeys: [BlockKey],
        missingKeys: [BlockKey]
    )
    case bitmapEvicted(
        key: BlockKey,
        cost: Int,
        currentByteTotal: Int,
        byteBudget: Int
    )
    case repaintMissing(key: BlockKey, kind: RasterDiagnosticFragmentKind)
    /// A raster lookup on the mount path found the bitmap; `fromBitmapCache` means it was promoted
    /// out of `BitmapCache` rather than already being resident.
    case rasterHit(key: BlockKey, kind: RasterDiagnosticFragmentKind, fromBitmapCache: Bool)
    /// A cell mounted with no layout entry. `placeholderVisible` is false for media-free items,
    /// whose gray gradient is suppressed.
    case emptyLayoutMount(index: Int, placeholderVisible: Bool)
    /// Once per mount pass: how many mounted cells currently show the full-cell gray gradient.
    case placeholderExposure(visibleCellCount: Int)
    /// The pipeline resolved an item's layout: `recomputed` is true when `LayoutCache` missed and
    /// the item was measured from scratch.
    case layoutResolved(index: Int, recomputed: Bool)
    /// One image request outcome inside `ImageActor`.
    case imageRequest(ImageRequestOutcome)
    /// A cold-archive lookup for a raster. Emitted by the archive tier only.
    case coldArchiveLookup(key: BlockKey, hit: Bool)
}

/// Where an `ImageActor` request was satisfied. Carries no URL.
@_spi(Diagnostics) public enum ImageRequestOutcome: Sendable {
    case decodedHit
    case networkFetch
    case localFileRead
}

/// Receives optional feed-local raster diagnostics. Keep the callback short because selected
/// events originate on the synchronous scroll path.
@_spi(Diagnostics) public struct RasterDiagnosticsObserver: Sendable {
    private let receive: @Sendable (RasterDiagnosticsEvent) -> Void

    public init(_ receive: @escaping @Sendable (RasterDiagnosticsEvent) -> Void) {
        self.receive = receive
    }

    func emit(_ event: RasterDiagnosticsEvent) {
        receive(event)
    }
}
