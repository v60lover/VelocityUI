// ShelfController+Surface.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

extension ShelfController {
    /// Hands the shelf a pooled surface (acquired by the host from `ShelfSurfacePool`). Configures it
    /// at the saved offset, hangs `contentLayer` under it and starts driving cards from its scroll.
    /// Must be called after every acquire: the pool resets surfaces on return.
    func attach(surface: ShelfScrollSurface) {
        adopt(surface: surface)
        surface.configure(
            viewport: CGSize(width: viewportWidth, height: configuration.height),
            contentWidth: contentWidth,
            restoredOffsetX: environment.shelfPool.savedOffsetX(for: slot.key))
        contentLayer.frame = CGRect(x: 0, y: 0, width: contentWidth, height: configuration.height)
        surface.attach(contentLayer: contentLayer)
        surface.applySnap(configuration.snap, cardWidth: configuration.cardWidth, spacing: configuration.spacing)
        surface.onScroll = { [weak self] x in self?.scrollOffsetDidChange(x) }
        surface.onInteractionChange = { [weak self] active in self?.setInteracting(active) }
        surface.hostedViewAt = { [weak self] point in self?.hostedView(atSurfacePoint: point) != nil }
        surface.containsHostedView = { [weak self] view in self?.hostedViews.isInsideHostedView(view) ?? false }
        scrollOffsetDidChange(surface.contentOffset.x)
    }

    /// Normal release path. Call BEFORE `ShelfSurfacePool.release`, which resets the surface and
    /// loses its offset. Records the offset so a later `attach` restores it; cards stay mounted.
    func detachSurface() {
        guard let surface else { return }
        surface.onScroll = nil
        surface.onInteractionChange = nil
        surface.hostedViewAt = nil
        surface.containsHostedView = nil
        finishDetach(offsetX: surface.contentOffset.x)
    }

    /// The pool took the surface for another shelf (`Lease.evicted` / `trim`), already reset. The
    /// reported offset is recorded; the shelf keeps showing its cards at that offset, undraggable.
    func surfaceWasReclaimed(offsetX: CGFloat) {
        finishDetach(offsetX: offsetX)
    }

    /// Tells the video controller a drag of this shelf started or ended. Idempotent per state.
    func setInteracting(_ active: Bool) {
        guard active != isInteracting else { return }
        isInteracting = active
        if active { environment.videoController.interactionDidBegin() } else { environment.videoController.interactionDidEnd() }
    }

    private func finishDetach(offsetX x: CGFloat) {
        setInteracting(false)
        environment.shelfPool.recordOffset(x, for: slot.key)
        adopt(surface: nil)
        setOffset(x)
        contentLayer.frame = CGRect(x: -x, y: 0, width: contentWidth, height: configuration.height)
        syncHostedViews()
    }
}
#endif
