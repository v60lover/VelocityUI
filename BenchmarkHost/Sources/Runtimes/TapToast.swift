// TapToast.swift

import UIKit

extension UIViewController {
    /// Shows `text` in a small label over the view and removes it after about a second.
    func showTapToast(_ text: String) {
        view.subviews.compactMap { $0 as? TapToastLabel }.forEach { $0.removeFromSuperview() }
        let label = TapToastLabel()
        label.text = "  \(text)  "
        label.font = .monospacedSystemFont(ofSize: 14, weight: .semibold)
        label.textColor = .white
        label.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        label.isUserInteractionEnabled = false
        label.sizeToFit()
        label.frame.size.height += 12
        label.center = CGPoint(x: view.bounds.midX, y: view.safeAreaInsets.top + 60)
        view.addSubview(label)
        UIView.animate(withDuration: 0.3, delay: 1.0, options: [.allowUserInteraction]) {
            label.alpha = 0
        } completion: { _ in
            label.removeFromSuperview()
        }
    }
}

private final class TapToastLabel: UILabel {}
