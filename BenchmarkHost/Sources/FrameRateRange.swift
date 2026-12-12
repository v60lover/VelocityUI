// FrameRateRange.swift

import QuartzCore

extension CAFrameRateRange {
    /// The screen's top rate. A programmatic scroll is not a touch, so on ProMotion iOS keeps a
    /// default display link at 60 Hz; a real finger fling runs at 120 Hz. Asking for the full
    /// rate makes the scripted scroll face the same 8.3 ms frame budget a user's fling does.
    static var benchmarkFullRate: CAFrameRateRange {
        CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
    }
}
