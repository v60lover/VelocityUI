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
    public func zoomDetail<Item: Identifiable, Detail: View>(
        item: Binding<Item?>,
        source: FeedZoomSource<Item.ID>,
        @ViewBuilder content: @escaping (Item) -> Detail
    ) -> some View where Item.ID: Sendable {
        background(ZoomDetailPresenter(item: item, source: source, content: content))
    }
}

/// An invisible child controller that presents the detail from its place in the hierarchy.
struct ZoomDetailPresenter<Item: Identifiable, Detail: View>: UIViewControllerRepresentable where Item.ID: Sendable {
    @Binding var item: Item?
    let source: FeedZoomSource<Item.ID>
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
        guard let old = coordinator.currentID, old != id, !coordinator.presentation.isDismissing else { return }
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
