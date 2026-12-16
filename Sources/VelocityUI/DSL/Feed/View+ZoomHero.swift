// View+ZoomHero.swift

#if canImport(UIKit)
import SwiftUI

/// Shared between one zoom presentation and its detail: `zoomHero()` reports where the photo
/// is, and `ZoomHeroPlaceholder` shows the cell's image until the real photo loads.
@MainActor
final class ZoomHeroBox {
    /// The hero view's frame in window coordinates, as of its last layout.
    private(set) var frame: CGRect?
    var image: CGImage?

    /// Written from layout, so it must not trigger a SwiftUI update.
    func report(_ frame: CGRect) {
        self.frame = frame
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
        modifier(ZoomHeroModifier())
    }
}

/// The cell's image, for the detail to show while its own photo loads (e.g. as an `AsyncImage`
/// placeholder). Draws the cell's crop centered at its own aspect, so it matches where that crop
/// sits in the full photo. Empty outside a `zoomDetail`.
public struct ZoomHeroPlaceholder: View {
    @Environment(\.zoomHeroBox) private var box

    public init() {}

    public var body: some View {
        GeometryReader { proxy in
            if let image = box?.image, proxy.size.height > 0 {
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
    @Environment(\.zoomHeroBox) private var box

    func body(content: Content) -> some View {
        content.background {
            if let box {
                GeometryReader { proxy in
                    let _ = box.report(proxy.frame(in: .global))
                    Color.clear
                }
            }
        }
    }
}
#endif
