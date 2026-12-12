// ItemAnimationPlan.swift

import CoreGraphics
import Foundation

/// What one items change animates. Captured before the change, applied after the layout pass that
/// follows it, then dropped.
struct ItemAnimationPlan {
    let duration: TimeInterval
    /// Screen Y of each item near the viewport before the change.
    let oldScreenY: [AnyHashable: CGFloat]
    let removedIDs: Set<AnyHashable>
    let oldOffsetY: CGFloat
}

/// One visible cell's animation after an items change.
enum ItemMove: Equatable {
    /// Starts `dy` points away from its new position (old minus new screen Y) and slides home.
    case slide(dy: CGFloat)
    case fadeIn
}

/// Pure: the move for a cell now at `newScreenY`, or nil when it shouldn't animate. A cell that
/// is off screen both before and after, or didn't move, stays still.
func itemMove(oldScreenY: CGFloat?, newScreenY: CGFloat, height: CGFloat, viewportHeight: CGFloat) -> ItemMove? {
    func onScreen(_ y: CGFloat) -> Bool { y < viewportHeight && y + height > 0 }
    guard let old = oldScreenY else { return onScreen(newScreenY) ? .fadeIn : nil }
    let dy = old - newScreenY
    guard abs(dy) > 0.5, onScreen(old) || onScreen(newScreenY) else { return nil }
    return .slide(dy: dy)
}
