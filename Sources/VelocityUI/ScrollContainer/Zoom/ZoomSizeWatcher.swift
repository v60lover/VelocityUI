// ZoomSizeWatcher.swift

#if canImport(UIKit)
import UIKit

/// An empty view that fills its superview and reports when that superview changes size (a
/// rotation, a split-view resize). A zoom flight or drag uses it to snap to an end state instead
/// of finishing against stale geometry.
@MainActor
final class ZoomSizeWatcher: UIView {
    private let onResize: () -> Void
    private var lastSize: CGSize

    init(in container: UIView, onResize: @escaping () -> Void) {
        self.onResize = onResize
        lastSize = container.bounds.size
        super.init(frame: container.bounds)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        isUserInteractionEnabled = false
        container.insertSubview(self, at: 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size
        onResize()
    }
}
#endif
