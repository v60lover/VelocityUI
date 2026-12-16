// View+ZoomDetail.swift

#if canImport(UIKit)
import SwiftUI

extension View {
    /// Shows `content` full screen when `item` becomes non-nil, growing it out of that item's
    /// cell in the feed connected to `source`, and shrinks it back into the cell when `item`
    /// becomes `nil` again.
    ///
    /// The source cell is hidden from the start of the open until the close lands. If the cell
    /// is off screen at either end, the detail fades and scales from or to the screen center
    /// instead. Set `item` to `nil` to close (for example from the detail's back button).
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
            if binding.wrappedValue != nil { binding.wrappedValue = nil }
        }
        guard let item else {
            coordinator.presentation.dismiss()
            return
        }
        let box = coordinator.heroBox
        let root = AnyView(content(item).environment(\.zoomHeroBox, box))
        if let host = coordinator.host {
            host.rootView = root
            return
        }
        let id = item.id
        // Set before the detail first lays out, so its hero shows the cell image from frame one.
        box.image = source.snapshot(of: id)
        let host = UIHostingController(rootView: root)
        let target = ZoomTarget(
            frame: { [weak source] in source?.frame(of: id) },
            snapshot: { [weak source] in source?.snapshot(of: id) },
            setHidden: { [weak source] hidden in source?.setHidden(hidden, for: id) },
            hero: { [weak box] view in box?.frame(in: view) }
        )
        if coordinator.presentation.present(host, from: controller, target: target) {
            coordinator.host = host
        }
    }
}
#endif
