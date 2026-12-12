// LayoutJumpMonitor.swift

import UIKit

/// Feeds `LayoutJumpDetector` once per frame during an `external` capture. Row positions come
/// from `rowTops` when the runtime supplies it, else from a collection view's visible cells.
@MainActor
final class LayoutJumpMonitor {
    private weak var scrollView: UIScrollView?
    private let rowTops: (() -> [Int: CGFloat])?
    private var link: CADisplayLink?
    private(set) var detector = LayoutJumpDetector()

    init(scrollView: UIScrollView, rowTops: (() -> [Int: CGFloat])?) {
        self.scrollView = scrollView
        self.rowTops = rowTops
    }

    func start() {
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let sv = scrollView else { return }
        let offset = sv.contentOffset.y
        // Only rows near the viewport: a store of every row ever laid out stays static anyway.
        let window = (offset - sv.bounds.height)...(offset + 2 * sv.bounds.height)
        let tops = (rowTops?() ?? Self.collectionViewTops(sv)).filter { window.contains($0.value) }
        detector.feed(tops: tops, offsetY: offset)
    }

    private static func collectionViewTops(_ sv: UIScrollView) -> [Int: CGFloat] {
        guard let cv = sv as? UICollectionView else { return [:] }
        var tops: [Int: CGFloat] = [:]
        for ip in cv.indexPathsForVisibleItems {
            if let cell = cv.cellForItem(at: ip) { tops[ip.item] = cell.frame.minY }
        }
        return tops
    }

    var summary: [String: Any] {
        ["count": detector.jumpCount, "maxPoints": Double(detector.maxJump), "framesChecked": detector.framesChecked]
    }
}
