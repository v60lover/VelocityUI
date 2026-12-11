// RasterArtifactCounter.swift

/// Counts the raster-bearing fragments in a `WorkingRange` window. Shared by the outer feed and
/// resident shelf slots so both size the `BitmapCache` budget with the same rule.
enum RasterArtifactCounter {
    /// Counts `.text` fragments across `range` — the only kind `RenderPipeline` rasterizes into
    /// `BitmapCache`; images, rounded backgrounds and geometry own no bitmap there. An index that is still a `WorkingRange`
    /// miss counts 0, so this is a starting-size estimate that catches up on the next boundary.
    @MainActor
    static func count(in range: Range<Int>, workingRange: WorkingRange) -> Int {
        var count = 0
        for index in range {
            guard let entry = workingRange.entry(at: index) else { continue }
            for fragment in entry.fragments {
                switch fragment.content {
                case .text:
                    count += 1
                case .image, .icon, .roundedBackground, .geometry, .video, .gif, .live:
                    continue
                }
            }
        }
        return count
    }
}
