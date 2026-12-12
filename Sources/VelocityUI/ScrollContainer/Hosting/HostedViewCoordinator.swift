// HostedViewCoordinator.swift

#if canImport(UIKit)
import UIKit

/// Feed-side placement of `HostingNode` views. Collects hosting slots from the tables, asks the
/// environment's `HostedViewStore` for their views and positions them in content coordinates,
/// above the interaction overlay so their touches never reach the feed's tap recognizers. A slot
/// without a view shows a plain placeholder of the same size, so nothing jumps.
@MainActor
final class HostedViewCoordinator: HostedViewOwner {
    struct Ref {
        let itemIndex: Int
        let nodeIndex: Int
        let key: BlockKey
        let descriptor: HostingDescriptor
        let content: HostedContentBox
    }

    private final class Slot {
        var view: UIView?
        var placeholder: CALayer?
        var itemIndex = 0
        var frame: CGRect = .zero
        var seenPass = 0
        var verticalScroll: HostedVerticalScroll = .feed
    }

    let store: HostedViewStore
    /// Called when the store changed something this feed shows; the feed re-runs its layout.
    var onChange: (() -> Void)?
    private var refs: [Ref] = []
    private var refsDirty = true
    private var slots: [BlockKey: Slot] = [:]
    private var idlePlaceholders: [CALayer] = []
    private var staleBuffer: [BlockKey] = []
    private var pass = 0

    init(store: HostedViewStore) { self.store = store }

    func tablesDidChange() { refsDirty = true }

    var isIdle: Bool { refs.isEmpty && slots.isEmpty && !refsDirty }

    func hostedViewsDidChange() { onChange?() }

    /// Views and placeholders currently placed, by key (diagnostics and tests).
    var placedViews: [BlockKey: UIView] { slots.compactMapValues(\.view) }
    var placeholderFrames: [BlockKey: CGRect] {
        slots.compactMapValues { $0.placeholder == nil ? nil : $0.frame }
    }

    private func rebuildRefsIfNeeded(_ tables: [NodeTable]) {
        guard refsDirty else { return }
        refsDirty = false
        refs.removeAll(keepingCapacity: true)
        for (itemIndex, table) in tables.enumerated() {
            var ordinals: [Int: Int]?
            for (nodeIndex, node) in table.nodes.enumerated() {
                guard case .hosting(let d) = node, let content = d.content else { continue }
                if ordinals == nil { ordinals = table.leafOrdinals() }
                let key = BlockKey(boxedItemID: table.itemID, index: ordinals?[nodeIndex] ?? nodeIndex,
                                   blockID: table.blockID(at: nodeIndex))
                refs.append(Ref(itemIndex: itemIndex, nodeIndex: nodeIndex, key: key, descriptor: d, content: content))
            }
        }
    }

    // MARK: - Scroll path

    /// Feed entry: views go into `view` above `anchor`, placeholders right below it.
    func sync(
        in view: UIView, below anchor: UIView, tables: [NodeTable], itemFrames: [CGRect],
        cells: [Int: RenderCell], fragments: (Int) -> [Fragment]?, keep: Range<Int>,
        viewportTop: CGFloat, viewportBottom: CGFloat
    ) {
        sync(viewParent: view, placeholderParent: view.layer, placeholderBelow: anchor.layer,
             tables: tables, itemFrames: itemFrames, cells: cells, fragments: fragments, keep: keep,
             viewport: CGRect(x: -.greatestFiniteMagnitude / 4, y: viewportTop,
                              width: .greatestFiniteMagnitude / 2, height: viewportBottom - viewportTop))
    }

    /// Places views and placeholders for mounted items in `keep`; releases every other slot.
    /// With no `viewParent` (a shelf without a scroll surface) every slot shows its placeholder.
    /// `fractionScale` folds in the container's own visibility, e.g. a shelf half off screen.
    func sync(
        viewParent: UIView?, placeholderParent: CALayer, placeholderBelow: CALayer?,
        tables: [NodeTable], itemFrames: [CGRect], cells: [Int: RenderCell],
        fragments: (Int) -> [Fragment]?, keep: Range<Int>, viewport: CGRect, fractionScale: CGFloat = 1
    ) {
        rebuildRefsIfNeeded(tables)
        if refs.isEmpty && slots.isEmpty { return }
        pass &+= 1
        var i = firstRef(atOrAfter: keep.lowerBound)
        while i < refs.count, refs[i].itemIndex < keep.upperBound {
            let ref = refs[i]
            i += 1
            guard cells[ref.itemIndex] != nil, ref.itemIndex < itemFrames.count,
                  let itemFragments = fragments(ref.itemIndex),
                  let local = localFrame(ofNode: ref.nodeIndex, in: itemFragments) else { continue }
            let origin = itemFrames[ref.itemIndex].origin
            let frame = local.offsetBy(dx: origin.x, dy: origin.y)
            let slot = slots[ref.key] ?? { let s = Slot(); slots[ref.key] = s; return s }()
            slot.seenPass = pass
            slot.itemIndex = ref.itemIndex
            slot.frame = frame
            slot.verticalScroll = ref.descriptor.verticalScroll
            let fraction = viewParent == nil ? 0 : visibleFraction(of: frame, in: viewport) * fractionScale
            let hosted = fraction > 0
                ? store.request(ref.key, content: ref.content, appearanceHash: ref.descriptor.appearanceHash,
                                fraction: fraction, owner: self)
                : nil
            if fraction <= 0, slot.view != nil { store.release(ref.key) }
            place(slot, view: hosted, frame: frame, in: viewParent, placeholderParent: placeholderParent,
                  below: placeholderBelow)
        }
        staleBuffer.removeAll(keepingCapacity: true)
        for (key, slot) in slots where slot.seenPass != pass { staleBuffer.append(key) }
        for key in staleBuffer { remove(key) }
    }

    private func place(
        _ slot: Slot, view hosted: UIView?, frame: CGRect, in view: UIView?,
        placeholderParent: CALayer, below anchor: CALayer?
    ) {
        if let hosted, let view {
            if hosted.superview !== view { view.addSubview(hosted) }
            if hosted.frame != frame { hosted.frame = frame }
            slot.view = hosted
            if let ph = slot.placeholder { retire(ph); slot.placeholder = nil }
            return
        }
        slot.view = nil
        let ph = slot.placeholder ?? {
            let layer = idlePlaceholders.popLast() ?? Self.makePlaceholder()
            slot.placeholder = layer
            return layer
        }()
        if ph.superlayer !== placeholderParent {
            if let anchor { placeholderParent.insertSublayer(ph, below: anchor) } else {
                ph.zPosition = 1
                placeholderParent.addSublayer(ph)
            }
        }
        if ph.frame != frame {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ph.frame = frame
            CATransaction.commit()
        }
    }

    private func remove(_ key: BlockKey) {
        guard let slot = slots.removeValue(forKey: key) else { return }
        store.release(key)
        if let ph = slot.placeholder { retire(ph) }
    }

    func tearDownAll() {
        for key in Array(slots.keys) { remove(key) }
    }

    // MARK: - Gestures

    /// The placed view under `point` (feed content space) and its drag policy.
    func hostedView(at point: CGPoint) -> (view: UIView, verticalScroll: HostedVerticalScroll)? {
        for slot in slots.values {
            if let view = slot.view, slot.frame.contains(point) { return (view, slot.verticalScroll) }
        }
        return nil
    }

    /// True when `view` is a placed hosted view or inside one.
    func isInsideHostedView(_ view: UIView?) -> Bool {
        guard let view else { return false }
        return slots.values.contains { slot in slot.view.map { view.isDescendant(of: $0) } ?? false }
    }

    // MARK: - Item animations

    /// Gives the item's hosted views the animation its cell layer just got.
    func mirror(_ animation: CAAnimation, forKey key: String, itemIndex: Int) {
        for slot in slots.values where slot.itemIndex == itemIndex {
            slot.view?.layer.add(animation, forKey: key)
            slot.placeholder?.add(animation, forKey: key)
        }
    }

    /// A removed item fades out with its cell: a snapshot of each of its views takes the
    /// view's place for the fade, while the live view itself is parked right away.
    func fadeOutViews(ofItemID itemID: AnyHashable, duration: TimeInterval) {
        for (key, slot) in slots where key.itemID == itemID {
            guard let live = slot.view, let parent = live.superview,
                  let snapshot = live.snapshotView(afterScreenUpdates: false) else { continue }
            snapshot.frame = live.frame
            parent.addSubview(snapshot)
            UIView.animate(withDuration: duration, animations: { snapshot.alpha = 0 },
                           completion: { _ in snapshot.removeFromSuperview() })
        }
    }

    // MARK: - Helpers

    private func retire(_ layer: CALayer) {
        layer.removeAllAnimations()
        layer.zPosition = 0
        layer.removeFromSuperlayer()
        idlePlaceholders.append(layer)
    }

    private static func makePlaceholder() -> CALayer {
        let layer = CALayer()
        layer.backgroundColor = UIColor.systemGray5.cgColor
        return layer
    }

    private func firstRef(atOrAfter itemIndex: Int) -> Int {
        var lo = 0, hi = refs.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if refs[mid].itemIndex < itemIndex { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    private func localFrame(ofNode nodeIndex: Int, in fragments: [Fragment]) -> CGRect? {
        for fragment in fragments where fragment.id == nodeIndex { return fragment.frame }
        return nil
    }

    private func visibleFraction(of frame: CGRect, in viewport: CGRect) -> CGFloat {
        guard frame.width > 0, frame.height > 0 else { return 0 }
        let w = max(0, min(frame.maxX, viewport.maxX) - max(frame.minX, viewport.minX))
        let h = max(0, min(frame.maxY, viewport.maxY) - max(frame.minY, viewport.minY))
        return (w / frame.width) * (h / frame.height)
    }
}
#endif
