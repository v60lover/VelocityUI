// View+ZoomDetail.swift

#if canImport(UIKit)
import SwiftUI

extension View {
    /// Shows `content` full screen when `item` becomes non-nil, growing it out of that item's
    /// cell in the feed connected to `source`, and shrinks it back into the cell when `item`
    /// becomes `nil` again.
    ///
    /// The source cell is hidden from the start of the open until the close lands. A detail that
    /// pages to another item sets `item` to it: that item's cell is hidden instead, and the close
    /// lands there, scrolling the feed to it first if needed. If there is no cell (the item is
    /// gone), the detail fades and scales from or to the screen center instead. Set `item` to
    /// `nil` to close (for example from the detail's back button).
    ///
    /// With a `destination`, the detail is itself a feed of items (a profile grid opening into a
    /// vertical feed of the same posts). Pass that feed's source here and to its
    /// `.zoomSource(_:)`. The open scrolls it so `item` starts at the top and lands on that cell's
    /// photo; the close starts from whichever item covers most of the screen then, and lands in
    /// that item's cell in `source`. `zoomHero()` is not needed in this mode.
    public func zoomDetail<Item: Identifiable, Detail: View>(
        item: Binding<Item?>,
        source: FeedZoomSource<Item.ID>,
        destination: FeedZoomSource<Item.ID>? = nil,
        @ViewBuilder content: @escaping (Item) -> Detail
    ) -> some View where Item.ID: Sendable {
        background(ZoomDetailPresenter(item: item, source: source, destination: destination, content: content))
    }
}

/// An invisible child controller that presents the detail from its place in the hierarchy.
struct ZoomDetailPresenter<Item: Identifiable, Detail: View>: UIViewControllerRepresentable where Item.ID: Sendable {
    @Binding var item: Item?
    let source: FeedZoomSource<Item.ID>
    let destination: FeedZoomSource<Item.ID>?
    let content: (Item) -> Detail

    @MainActor
    final class Coordinator {
        let presentation = ZoomPresentation()
        var host: UIHostingController<AnyView>?
        /// One per presentation, so a new detail never sees the last one's hero frame.
        var heroBox = ZoomHeroBox()
        /// The item the detail shows now: the one the close lands in.
        var currentID: Item.ID?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .clear
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        let coordinator = context.coordinator
        let binding = $item
        coordinator.presentation.onDismissed = { [weak coordinator] in
            coordinator?.host = nil
            coordinator?.heroBox = ZoomHeroBox()
            coordinator?.currentID = nil
            if binding.wrappedValue != nil { binding.wrappedValue = nil }
        }
        guard let item else {
            coordinator.presentation.dismiss()
            return
        }
        let box = coordinator.heroBox
        if let host = coordinator.host {
            moveCurrent(to: item.id, coordinator: coordinator)
            host.rootView = AnyView(content(item).environment(\.zoomHeroBox, box))
            return
        }
        // Set before the detail first lays out, so its hero shows the cell image from frame one.
        box.currentID = AnyHashable(item.id)
        box.images[AnyHashable(item.id)] = source.snapshot(of: item.id)
        let host = UIHostingController(rootView: AnyView(content(item).environment(\.zoomHeroBox, box)))
        coordinator.currentID = item.id
        if coordinator.presentation.present(host, from: controller, target: target(coordinator)) {
            coordinator.host = host
        } else {
            coordinator.currentID = nil
        }
    }

    /// The detail paged to `id`: its cell is the one to hide and to close into.
    private func moveCurrent(to id: Item.ID, coordinator: Coordinator) {
        guard !coordinator.presentation.isDismissing else { return }
        Self.setCurrent(id, coordinator: coordinator, source: source)
    }

    private static func setCurrent(_ id: Item.ID, coordinator: Coordinator, source: FeedZoomSource<Item.ID>) {
        guard let old = coordinator.currentID, old != id else { return }
        source.setHidden(false, for: old)
        source.setHidden(true, for: id)
        coordinator.currentID = id
        let box = coordinator.heroBox
        box.currentID = AnyHashable(id)
        if box.images[AnyHashable(id)] == nil {
            box.images[AnyHashable(id)] = source.snapshot(of: id)
        }
    }

    /// Reads the current item on every call, so a close after paging lands in the right cell.
    private func target(_ coordinator: Coordinator) -> ZoomTarget {
        guard let destination else { return detailTarget(coordinator) }
        var target = ZoomTarget(
            frame: { [weak source, weak coordinator] in
                coordinator?.currentID.flatMap { source?.frame(of: $0) }
            },
            reveal: { [weak source, weak coordinator] in
                if let id = coordinator?.currentID { source?.reveal(id) }
            },
            setHidden: { [weak source, weak destination, weak coordinator] hidden in
                guard let source, let id = coordinator?.currentID else { return }
                source.setHidden(hidden, for: id)
                // The close has landed: the grid cell shows again, so its video comes back.
                if !hidden, let destination { Self.handVideoBack(id, from: destination, to: source) }
            },
            hero: { [weak destination, weak coordinator] view in
                guard let id = coordinator?.currentID, let rect = destination?.heroFrame(of: id) else { return nil }
                return view.convert(rect, from: nil)
            }
        )
        target.prepareOpen = { [weak source, weak destination, weak coordinator] in
            guard let source, let destination, let id = coordinator?.currentID else { return }
            destination.scrollToTop(id)
            Self.handVideoIn(id, from: source, to: destination)
        }
        target.prepareClose = { [weak source, weak destination, weak coordinator] in
            guard let source, let coordinator, let id = destination?.mostVisibleID() else { return }
            Self.setCurrent(id, coordinator: coordinator, source: source)
        }
        return target
    }

    /// Opening into a destination feed: the grid's videos are covered, and the tapped item's
    /// player moves to its cell in the destination (once that cell registers its video). Both
    /// feeds must share one `VideoController`; otherwise nothing moves.
    private static func handVideoIn(_ id: Item.ID, from source: FeedZoomSource<Item.ID>,
                                    to destination: FeedZoomSource<Item.ID>) {
        guard let controller = source.videoController(), controller === destination.videoController() else { return }
        controller.setCovered(source.mountedVideoKeys())
        if let key = source.videoKey(of: id) { controller.handOff(from: key, toItem: AnyHashable(id)) }
    }

    /// The close landed in `id`'s grid cell: uncover the grid and move the destination's player
    /// for `id` back to it. A move with no grid video to land in is dropped, not left waiting.
    private static func handVideoBack(_ id: Item.ID, from destination: FeedZoomSource<Item.ID>,
                                      to source: FeedZoomSource<Item.ID>) {
        guard let controller = source.videoController(), controller === destination.videoController() else { return }
        controller.cancelHandOff()
        controller.setCovered([])
        if let key = destination.videoKey(of: id) { controller.handOff(from: key, toItem: AnyHashable(id)) }
        controller.cancelHandOff()
    }

    /// A single-item (or paging) detail that marks its photo with `zoomHero()`.
    private func detailTarget(_ coordinator: Coordinator) -> ZoomTarget {
        let box = coordinator.heroBox
        return ZoomTarget(
            frame: { [weak source, weak coordinator] in
                coordinator?.currentID.flatMap { source?.frame(of: $0) }
            },
            reveal: { [weak source, weak coordinator] in
                if let id = coordinator?.currentID { source?.reveal(id) }
            },
            setHidden: { [weak source, weak coordinator] hidden in
                if let id = coordinator?.currentID { source?.setHidden(hidden, for: id) }
            },
            hero: { [weak box] view in box?.frame(in: view) }
        )
    }
}
#endif
