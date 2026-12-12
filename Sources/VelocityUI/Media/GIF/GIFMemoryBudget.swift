// GIFMemoryBudget.swift

#if canImport(UIKit)
import Foundation

/// Byte budget for decoded GIF frames: one ring per player plus a ceiling for the whole feed.
/// Built once by `RenderEnvironment` from the device RAM tier and passed into `GIFActor`.
@_spi(Diagnostics) public struct GIFMemoryBudget: Sendable, Equatable {
    /// Upper bound for one player's frame ring (a ring always keeps at least 2 frames).
    public let perGIFBytes: Int
    /// Upper bound for all rings of one feed; least visible players shrink to 1 frame first.
    public let feedCeilingBytes: Int

    public init(perGIFBytes: Int, feedCeilingBytes: Int) {
        precondition(perGIFBytes > 0, "GIFMemoryBudget: perGIFBytes must be positive")
        precondition(feedCeilingBytes >= perGIFBytes, "GIFMemoryBudget: feed ceiling below per-GIF budget")
        self.perGIFBytes = perGIFBytes
        self.feedCeilingBytes = feedCeilingBytes
    }

    /// RAM tier: up to 3 GB -> 4 MB, up to 6 GB -> 8 MB, more -> 16 MB per GIF.
    /// The feed ceiling is 8 GIFs' worth.
    public static func forPhysicalMemory(_ bytes: UInt64) -> GIFMemoryBudget {
        let gib: UInt64 = 1 << 30
        let mib = 1 << 20
        let perGIF = bytes <= 3 * gib ? 4 * mib : bytes <= 6 * gib ? 8 * mib : 16 * mib
        return GIFMemoryBudget(perGIFBytes: perGIF, feedCeilingBytes: 8 * perGIF)
    }

    /// Mid tier (8 MB per GIF), for a `GIFActor` built without a device tier.
    public static var standard: GIFMemoryBudget { forPhysicalMemory(6 << 30) }

    /// Frames one ring may hold: every frame when the whole GIF fits, else
    /// `clamp(perGIFBytes / frameBytes, 2, frameCount)`.
    func ringCapacity(frameBytes: Int, frameCount: Int) -> Int {
        guard frameCount > 0 else { return 0 }
        guard frameBytes > 0 else { return frameCount }
        if frameBytes * frameCount <= perGIFBytes { return frameCount }
        return min(max(perGIFBytes / frameBytes, 2), frameCount)
    }
}

/// Decoded size of one BGRA8888 frame. The single helper for both ring capacity and accounting.
nonisolated func gifFrameBytes(pixelWidth: Int, pixelHeight: Int) -> Int {
    pixelWidth * pixelHeight * 4
}
#endif
