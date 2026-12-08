// ShelfHost.swift

#if canImport(UIKit)
import UIKit

/// Plain rectangular clip for a shelf that has no scroll surface. Non-interactive so outer taps
/// still reach the feed's overlay; the clip comes from UIKit, not from a `CALayer` mask we set.
@MainActor
final class ShelfClipView: UIView {
    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

/// One hosted shelf: its controller plus where it sits in the feed. Lives only while the shelf
/// is resident and its outer cell is mounted.
@MainActor
final class ShelfHost {
    let key: BlockKey
    let controller: ShelfController
    var appearanceHash: Int
    /// Index of the outer row hosting this shelf; refreshed every sync pass.
    var itemIndex = 0
    var frame: CGRect = .zero
    var clip: ShelfClipView?
    var seenPass = 0

    init(key: BlockKey, controller: ShelfController, appearanceHash: Int) {
        self.key = key
        self.controller = controller
        self.appearanceHash = appearanceHash
    }

    /// Offset to save when this host goes away.
    var currentOffsetX: CGFloat { controller.surface?.contentOffset.x ?? controller.offsetX }
}
#endif
