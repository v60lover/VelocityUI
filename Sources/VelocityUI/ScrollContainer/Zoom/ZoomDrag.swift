// ZoomDrag.swift

#if canImport(UIKit)
import UIKit

/// The drag-to-dismiss curve. Everything is a pure function of the finger's translation, so
/// dragging back toward the start undoes the shrink and the dim.
enum ZoomDrag {
    /// How much the card shrinks at full progress (one screen width of travel).
    static let scaleLoss: CGFloat = 0.35
    /// Progress past which a release closes the detail.
    static let closeProgress: CGFloat = 0.25
    /// A release faster than this, along the drag, closes; this fast back toward the start springs back.
    static let closeVelocity: CGFloat = 600

    /// Travel as a share of the screen width, clamped to 0...1.
    static func progress(_ translation: CGPoint, width: CGFloat) -> CGFloat {
        guard width > 0 else { return 0 }
        return min(hypot(translation.x, translation.y) / width, 1)
    }

    static func scale(progress: CGFloat) -> CGFloat { 1 - scaleLoss * progress }

    static func dim(progress: CGFloat) -> CGFloat { ZoomAnimator.dimAlpha * (1 - progress) }

    /// The detail's transform: moved by the finger, shrunk around its center. With `scales` off
    /// (Reduce Motion) it only moves.
    static func transform(_ translation: CGPoint, width: CGFloat, scales: Bool = true) -> CGAffineTransform {
        let factor = scales ? scale(progress: progress(translation, width: width)) : 1
        return CGAffineTransform(translationX: translation.x, y: translation.y).scaledBy(x: factor, y: factor)
    }

    static func shouldClose(translation: CGPoint, velocity: CGPoint, width: CGFloat) -> Bool {
        let length = hypot(translation.x, translation.y)
        let along = length > 0 ? (velocity.x * translation.x + velocity.y * translation.y) / length : 0
        if along > closeVelocity { return true }
        if along < -closeVelocity { return false }
        return progress(translation, width: width) > closeProgress
    }
}
#endif
