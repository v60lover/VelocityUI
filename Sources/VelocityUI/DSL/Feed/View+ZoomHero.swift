// View+ZoomHero.swift

#if canImport(UIKit)
import SwiftUI

/// Shared between one zoom presentation and its detail: `zoomHero()` marks where the photo
/// is, and `ZoomHeroPlaceholder` shows the cell's image until the real photo loads.
@MainActor
final class ZoomHeroBox {
    /// Plain UIViews laid out with each hero, so UIKit can convert their rects exactly.
    /// `nil` is the key of an untagged `zoomHero()`.
    private var markers: [AnyHashable?: Weak] = [:]
    /// Cell images by item ID, for the placeholder.
    var images: [AnyHashable: CGImage] = [:]
    /// The item the detail shows now; picks the hero when the detail tags several.
    var currentID: AnyHashable?

    private struct Weak { weak var view: UIView? }

    fileprivate func setMarker(_ view: UIView, for id: AnyHashable?) {
        markers[id] = Weak(view: view)
    }

    /// The current hero's rect in `view`'s own coordinates, or `nil` before it is laid out or
    /// when it is not inside `view`. UIKit's conversion keeps this right while `view` moves.
    func frame(in view: UIView) -> CGRect? {
        let marker = currentID.flatMap { markers[$0]?.view } ?? markers[nil]?.view
        guard let marker, marker.isDescendant(of: view), marker.bounds.width > 0, marker.bounds.height > 0
        else { return nil }
        return marker.convert(marker.bounds, to: view)
    }

    func image(for id: AnyHashable?) -> CGImage? {
        (id ?? currentID).flatMap { images[$0] }
    }
}

private struct ZoomHeroBoxKey: EnvironmentKey {
    static let defaultValue: ZoomHeroBox? = nil
}

extension EnvironmentValues {
    var zoomHeroBox: ZoomHeroBox? {
        get { self[ZoomHeroBoxKey.self] }
        set { self[ZoomHeroBoxKey.self] = newValue }
    }
}

extension View {
    /// Marks the detail's photo for a zoom transition opened with `zoomDetail`: the transition
    /// grows the cell into this view's frame and shrinks it back from there. Outside a
    /// `zoomDetail` it does nothing.
    ///
    /// Put it on the photo's own frame (after its aspect ratio), not on a wider container:
    /// the transition treats this whole frame as the photo. Assumes the cell shows the center
    /// crop of the same photo (an image node with `.fill`).
    public func zoomHero() -> some View {
        modifier(ZoomHeroModifier(id: nil))
    }

    /// `zoomHero()` for a detail that shows several items (a pager): tags this photo with its
    /// item's `id`, and the transition uses the photo of the item the detail shows now.
    public func zoomHero<ID: Hashable>(id: ID) -> some View {
        modifier(ZoomHeroModifier(id: AnyHashable(id)))
    }
}

/// The cell's image, for the detail to show while its own photo loads (e.g. as an `AsyncImage`
/// placeholder). Draws the cell's crop centered at its own aspect, so it matches where that crop
/// sits in the full photo. The cell only kept that crop, so `blurHash` (the photo's BlurHash)
/// fills the rest of the frame. Without a zoom detail it shows just the BlurHash, if any.
public struct ZoomHeroPlaceholder: View {
    @Environment(\.zoomHeroBox) private var box
    private let id: AnyHashable?
    private let blur: CGImage?

    public init(blurHash: String? = nil) {
        id = nil
        blur = blurHash.flatMap { decodeBlurHashPlaceholder($0, targetSize: .zero, cornerRadius: 0) }
    }

    /// The placeholder of item `id` in a detail that shows several items.
    public init<ID: Hashable>(id: ID, blurHash: String? = nil) {
        self.id = AnyHashable(id)
        blur = blurHash.flatMap { decodeBlurHashPlaceholder($0, targetSize: .zero, cornerRadius: 0) }
    }

    public var body: some View {
        GeometryReader { proxy in
            if let blur {
                Image(decorative: blur, scale: 1).resizable()
            }
            if let image = box?.image(for: id), proxy.size.height > 0 {
                let aspect = CGFloat(image.width) / CGFloat(max(image.height, 1))
                let rect = ZoomGeometry.inscribed(aspect: aspect, in: CGRect(origin: .zero, size: proxy.size))
                Image(decorative: image, scale: 1)
                    .resizable()
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
            }
        }
    }
}

private struct ZoomHeroModifier: ViewModifier {
    let id: AnyHashable?
    @Environment(\.zoomHeroBox) private var box

    func body(content: Content) -> some View {
        content.background {
            if let box { ZoomHeroMarker(box: box, id: id) }
        }
    }
}
private struct ZoomHeroMarker: UIViewRepresentable {
    let box: ZoomHeroBox
    let id: AnyHashable?

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        box.setMarker(view, for: id)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        box.setMarker(view, for: id)
    }
}
#endif
