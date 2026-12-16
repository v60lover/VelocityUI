// FeedZoomSource.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

/// The callbacks a feed registers on a `FeedZoomSource`. Each closure holds the feed weakly.
@MainActor
struct FeedZoomBinding<ID: Hashable & Sendable> {
    let owner: ObjectIdentifier
    let frame: (ID) -> CGRect?
    let snapshot: (ID) -> CGImage?
    let reveal: (ID) -> Void
    let applyHidden: (ID) -> Void
    let heroFrame: (ID) -> CGRect?
    let scrollToTop: (ID) -> Void
    let mostVisible: () -> ID?
    let videoKey: (ID) -> BlockKey?
    let mountedVideoKeys: () -> Set<BlockKey>
    let videoController: () -> VideoController?
}

/// A handle a zoom transition uses to ask a feed about one item's cell: where it is, what it
/// shows, and to hide it while a card stands in for it.
///
/// Create one per screen, owned by that screen (e.g. `@State`), and pass it to the feed with
/// `AsyncFeed.zoomSource(_:)` or `FeedScrollView.zoomSource`. A source serves one feed at a time;
/// the feed holds it weakly. Every call is synchronous and cheap enough to run inside a gesture
/// callback. With no feed attached, queries return `nil` and `reveal` does nothing.
@MainActor
public final class FeedZoomSource<ID: Hashable & Sendable> {

    private var binding: FeedZoomBinding<ID>?
    private var hiddenIDs: Set<ID> = []

    public init() {}

    /// The item's cell rect in window coordinates as of now. `nil` when no feed is attached,
    /// the item is not in the feed, the feed is off-window, or the cell is wholly off screen.
    /// A partly visible cell returns its full rect.
    public func frame(of id: ID) -> CGRect? {
        binding?.frame(id)
    }

    /// The decoded image currently shown by the cell's largest media element (image, GIF or
    /// video), when that cell is mounted and holds one. `nil` otherwise. Costs no decode or render.
    public func snapshot(of id: ID) -> CGImage? {
        binding?.snapshot(id)
    }

    /// Scrolls the feed without animation so the item's cell is fully on screen, and lays it
    /// out so `frame(of:)` answers right after. No-op if the item is already fully visible or
    /// absent.
    public func reveal(_ id: ID) {
        binding?.reveal(id)
    }

    /// Hides or shows the item's cell. Keyed by item ID: the hide survives scrolling and cell
    /// reuse, and applies when the item mounts later. Showing an ID that is not hidden, or not in
    /// the feed, is a no-op.
    public func setHidden(_ hidden: Bool, for id: ID) {
        let changed = hidden ? hiddenIDs.insert(id).inserted : hiddenIDs.remove(id) != nil
        if changed { binding?.applyHidden(id) }
    }

    /// The window rect of the cell's largest media element, or the whole cell when it shows no
    /// media yet. `nil` like `frame(of:)`. A zoom uses it to land a card on a photo inside a
    /// feed cell.
    func heroFrame(of id: ID) -> CGRect? {
        binding?.heroFrame(id)
    }

    /// Scrolls the feed without animation so the item's cell starts at the visible top (as far as
    /// the content allows), and lays it out.
    func scrollToTop(_ id: ID) {
        binding?.scrollToTop(id)
    }

    /// The item whose cell covers the most of the visible area, or `nil` when none is mounted.
    func mostVisibleID() -> ID? {
        binding?.mostVisible()
    }

    /// The key of the largest video in the item's mounted cell, once it is registered.
    func videoKey(of id: ID) -> BlockKey? {
        binding?.videoKey(id)
    }

    /// The keys of every registered video in the mounted cells.
    func mountedVideoKeys() -> Set<BlockKey> {
        binding?.mountedVideoKeys() ?? []
    }

    /// The video controller of the attached feed's environment.
    func videoController() -> VideoController? {
        binding?.videoController()
    }

    /// Whether `setHidden(true, for:)` is in effect for the item.
    public func isHidden(_ id: ID) -> Bool {
        !hiddenIDs.isEmpty && hiddenIDs.contains(id)
    }

    func attach(_ binding: FeedZoomBinding<ID>) {
        self.binding = binding
    }

    /// Only the feed that attached last may detach, so a feed handing the source to a newer
    /// feed cannot cut that feed off.
    func detach(owner: ObjectIdentifier) {
        if binding?.owner == owner { binding = nil }
    }
}
#endif
