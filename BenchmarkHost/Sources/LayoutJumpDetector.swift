// LayoutJumpDetector.swift

import CoreGraphics
import QuartzCore

/// Finds frames where on-screen rows moved apart: a row grew or shrank once it was measured
/// and pushed the rows below it. Such frames arrive on time, so no hitch metric sees them, yet
/// the eye sees the feed twitch.
///
/// Scrolling moves every row by the same amount, so the check compares rows with each other,
/// never with the scroll speed: it does not depend on when in the frame the offset is read.
/// A shift of the whole viewport at once is not counted; it needs the scroll physics to tell
/// from a fling, and the display link reads the offset too unevenly for that.
struct LayoutJumpDetector {
    /// Rows may differ by sub-pixel rounding; anything larger is a layout change.
    static let threshold: CGFloat = 1.5

    private(set) var jumpCount = 0
    private(set) var maxJump: CGFloat = 0
    private(set) var framesChecked = 0

    private var lastOnScreen: [Int: CGFloat] = [:]

    /// `tops`: content-space top edge of each mounted row, keyed by row id.
    mutating func feed(tops: [Int: CGFloat], offsetY: CGFloat) {
        let onScreen = tops.mapValues { $0 - offsetY }
        defer { lastOnScreen = onScreen }
        let deltas = onScreen.compactMap { id, y in lastOnScreen[id].map { y - $0 } }
        guard deltas.count >= 2, let lo = deltas.min(), let hi = deltas.max() else { return }
        framesChecked += 1
        let spread = hi - lo
        if spread > Self.threshold {
            jumpCount += 1
            maxJump = max(maxJump, spread)
        }
    }
}
