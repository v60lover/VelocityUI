// RasterArtifactCounter.swift

/// Counts the raster-bearing fragments in a `WorkingRange` window. Shared by the outer feed and
/// resident shelf slots so both size the `BitmapCache` budget with the same rule.
enum RasterArtifactCounter {
    /// Counts `.text` (any `codeBlockRole`), `.table` and `.mathBlock` fragments across `range`.
    /// These are the kinds `RenderPipeline` rasterizes into `BitmapCache`; images, synthetic
    /// code chrome and geometry own no bitmap there. An index that is still a `WorkingRange`
    /// miss counts 0, so this is a starting-size estimate that catches up on the next boundary.
    @MainActor
    static func count(in range: Range<Int>, workingRange: WorkingRange) -> Int {
        var count = 0
        for index in range {
            guard let entry = workingRange.entry(at: index) else { continue }
            for fragment in entry.fragments {
                switch fragment.content {
                case .text, .table, .mathBlock:
                    count += 1
                case .image, .codeBlockBackground, .codeCopyIcon, .geometry, .video, .gif:
                    continue
                }
            }
        }
        return count
    }
}
