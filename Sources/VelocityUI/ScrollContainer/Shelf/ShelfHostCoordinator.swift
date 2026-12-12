// ShelfHostCoordinator.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

/// Feed-side owner of hosted shelves. `updateResidency` runs on the outer boundary event only;
/// `sync` runs on the synchronous scroll path and allocates nothing in steady state.
@MainActor
final class ShelfHostCoordinator {
    struct Ref {
        let itemIndex: Int
        let nodeIndex: Int
        let descriptor: ShelfDescriptor
    }

    let environment: RenderEnvironment
    private let cellPool: CellPool
    private let mediaDispatcher: MediaDispatcher
    private var refs: [Ref] = []
    private var refsDirty = true
    private(set) var hosts: [BlockKey: ShelfHost] = [:]
    private var idleClips: [ShelfClipView] = []
    private var staleBuffer: [BlockKey] = []
    private var pass = 0
    /// Receives taps on any hosted surface, as a point in the feed's content space.
    var onTap: ((CGPoint) -> Void)?

    init(environment: RenderEnvironment, cellPool: CellPool, mediaDispatcher: MediaDispatcher) {
        self.environment = environment
        self.cellPool = cellPool
        self.mediaDispatcher = mediaDispatcher
    }

    func tablesDidChange() { refsDirty = true }

    var isIdle: Bool { refs.isEmpty && hosts.isEmpty && !refsDirty }

    private func rebuildRefsIfNeeded(_ tables: [NodeTable]) {
        guard refsDirty else { return }
        refsDirty = false
        refs.removeAll(keepingCapacity: true)
        for (itemIndex, table) in tables.enumerated() {
            for (nodeIndex, node) in table.nodes.enumerated() {
                if case .shelf(let descriptor) = node {
                    refs.append(Ref(itemIndex: itemIndex, nodeIndex: nodeIndex, descriptor: descriptor))
                }
            }
        }
    }

    // MARK: - Residency (boundary event)

    /// Applies the gate for the shelves inside the outer prefetch window, most visible first:
    /// shelves within `lookahead` of the viewport, plus those whose item is in `warmItems`, the
    /// items the feed itself is warming. Returns true when residency changed.
    func updateResidency(
        tables: [NodeTable], itemFrames: [CGRect], viewportTop: CGFloat, viewportBottom: CGFloat, lookahead: CGFloat,
        warmItems: Range<Int> = 0..<0, workingRange: WorkingRange, feedWidth: CGFloat, displayScale: CGFloat
    ) -> Bool {
        rebuildRefsIfNeeded(tables)
        let pool = environment.shelfPool
        guard !refs.isEmpty || pool.residentCount > 0 else { return false }
        var frames: [CGRect] = []
        frames.reserveCapacity(refs.count)
        for ref in refs { frames.append(ref.itemIndex < itemFrames.count ? itemFrames[ref.itemIndex] : .zero) }
        let range = ShelfResidencyGate.windowRange(
            shelfFrames: frames, viewportTop: viewportTop, viewportBottom: viewportBottom, lookahead: lookahead)
        let inWindow = Set(range).union(refs.indices.filter { warmItems.contains(refs[$0].itemIndex) })
        let center = (viewportTop + viewportBottom) / 2
        let ordered = inWindow.sorted { abs(frames[$0].midY - center) < abs(frames[$1].midY - center) }
        let windowKeys = ordered.map { refs[$0].descriptor.shelfKey }

        let transition = ShelfResidencyGate.transition(resident: pool.residentKeys, window: windowKeys)
        for key in transition.exited {
            if let host = hosts[key] { tearDown(host) }
        }
        let update = pool.updateResidency(windowKeys: windowKeys, offsetX: { pool.savedOffsetX(for: $0) })
        for slot in update.entered {
            guard let ref = refs.first(where: { $0.descriptor.shelfKey == slot.key }) else { continue }
            warm(slot, descriptor: ref.descriptor,
                 viewportWidth: warmViewportWidth(
                    for: ref, itemFrames: itemFrames, workingRange: workingRange, feedWidth: feedWidth),
                 displayScale: displayScale)
        }
        return !transition.isEmpty
    }

    // MARK: - Scroll path

    /// Hosts, positions and releases shelves for the current viewport. Synchronous; allocates only
    /// when a shelf is first mounted. `fragments` gives an item's laid-out fragments, including
    /// while an appearance-only change waits for re-commit, so the shelf is not torn down then.
    func sync(
        in view: UIView, below anchor: UIView, tables: [NodeTable], itemFrames: [CGRect],
        cells: [Int: RenderCell], fragments: (Int) -> [Fragment]?, keep: Range<Int>,
        viewportTop: CGFloat, viewportBottom: CGFloat, displayScale: CGFloat
    ) {
        rebuildRefsIfNeeded(tables)
        if refs.isEmpty && hosts.isEmpty { return }
        pass &+= 1
        var i = firstRef(atOrAfter: keep.lowerBound)
        while i < refs.count, refs[i].itemIndex < keep.upperBound {
            let ref = refs[i]
            i += 1
            let key = ref.descriptor.shelfKey
            guard cells[ref.itemIndex] != nil, ref.itemIndex < itemFrames.count,
                  environment.shelfPool.slot(for: key) != nil,
                  let itemFragments = fragments(ref.itemIndex),
                  let local = localFrame(ofNode: ref.nodeIndex, in: itemFragments) else { continue }
            let origin = itemFrames[ref.itemIndex].origin
            let frame = local.offsetBy(dx: origin.x, dy: origin.y)
            guard let host = host(for: ref, frame: frame, displayScale: displayScale) else { continue }
            host.seenPass = pass
            host.itemIndex = ref.itemIndex
            if host.appearanceHash != ref.descriptor.appearanceHash {
                host.appearanceHash = ref.descriptor.appearanceHash
                host.controller.setTables(ref.descriptor.cards)
                resetContentFrame(host)
            }
            place(host, frame: frame, in: view, below: anchor,
                  fraction: visibleFraction(of: frame, top: viewportTop, bottom: viewportBottom))
            host.controller.updateMediaPlacement(ShelfMediaPlacement(
                hostFrame: frame,
                feedViewport: CGRect(x: frame.minX, y: viewportTop, width: frame.width, height: viewportBottom - viewportTop)))
        }
        staleBuffer.removeAll(keepingCapacity: true)
        for (key, host) in hosts where host.seenPass != pass { staleBuffer.append(key) }
        for key in staleBuffer { if let host = hosts[key] { tearDown(host) } }
    }

    private func host(for ref: Ref, frame: CGRect, displayScale: CGFloat) -> ShelfHost? {
        let key = ref.descriptor.shelfKey
        if let existing = hosts[key] {
            if existing.controller.viewportWidth == frame.width { return existing }
            tearDown(existing)
        }
        guard let slot = environment.shelfPool.slot(for: key) else { return nil }
        let d = ref.descriptor
        let controller = ShelfController(
            slot: slot, tables: d.cards,
            configuration: .init(d),
            viewportWidth: frame.width, displayScale: displayScale, environment: environment,
            cellPool: cellPool, mediaDispatcher: mediaDispatcher)
        let host = ShelfHost(key: key, controller: controller, appearanceHash: d.appearanceHash)
        hosts[key] = host
        resetContentFrame(host)
        controller.scrollOffsetDidChange(environment.shelfPool.savedOffsetX(for: key))
        return host
    }

    private func place(_ host: ShelfHost, frame: CGRect, in view: UIView, below anchor: UIView, fraction: CGFloat) {
        let pool = environment.shelfSurfacePool
        if fraction > 0 {
            if host.controller.surface == nil {
                acquireSurface(for: host, frame: frame, fraction: fraction, in: view, below: anchor)
            } else {
                pool.updateVisibleFraction(fraction, for: host.key)
            }
        } else if host.controller.surface != nil {
            releaseSurface(of: host)
        }
        host.frame = frame
        if let surface = host.controller.surface {
            if surface.frame != frame { surface.frame = frame }
        } else {
            let clip = ensureClip(for: host, in: view, below: anchor)
            if clip.frame != frame { clip.frame = frame }
        }
    }

    private func acquireSurface(
        for host: ShelfHost, frame: CGRect, fraction: CGFloat, in view: UIView, below anchor: UIView
    ) {
        guard let lease = environment.shelfSurfacePool.acquire(for: host.key, visibleFraction: fraction) else { return }
        if let evicted = lease.evicted, let victim = hosts[evicted.key] {
            victim.controller.surfaceWasReclaimed(offsetX: evicted.offsetX)
            _ = ensureClip(for: victim, in: view, below: anchor)
        }
        host.controller.attach(surface: lease.surface)
        lease.surface.onTap = { [weak self] point in self?.onTap?(point) }
        lease.surface.frame = frame
        if lease.surface.superview !== view { view.addSubview(lease.surface) }
        retireClip(of: host)
    }

    /// `detachSurface` first: it records the offset before the pool resets the surface.
    private func releaseSurface(of host: ShelfHost) {
        guard let surface = host.controller.surface else { return }
        host.controller.detachSurface()
        environment.shelfSurfacePool.release(host.key)
        surface.removeFromSuperview()
    }

    func tearDown(_ host: ShelfHost) {
        if host.controller.surface != nil {
            releaseSurface(of: host)
        } else {
            environment.shelfPool.recordOffset(host.currentOffsetX, for: host.key)
        }
        host.controller.teardown()
        retireClip(of: host)
        hosts[host.key] = nil
    }

    func tearDownAll() {
        for host in Array(hosts.values) { tearDown(host) }
    }

    // MARK: - Hosting helpers

    private func ensureClip(for host: ShelfHost, in view: UIView, below anchor: UIView) -> ShelfClipView {
        let clip: ShelfClipView
        if let existing = host.clip {
            clip = existing
        } else {
            clip = idleClips.popLast() ?? ShelfClipView()
            host.clip = clip
        }
        if clip.superview !== view { view.insertSubview(clip, belowSubview: anchor) }
        let content = host.controller.contentLayer
        if content.superlayer !== clip.layer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            resetContentFrame(host)
            clip.layer.addSublayer(content)
            CATransaction.commit()
        }
        return clip
    }

    private func retireClip(of host: ShelfHost) {
        guard let clip = host.clip else { return }
        clip.removeFromSuperview()
        host.clip = nil
        idleClips.append(clip)
    }

    /// Without a surface the content layer sits at `x = -offsetX`; with one, the surface scrolls it.
    private func resetContentFrame(_ host: ShelfHost) {
        let c = host.controller
        let x = c.surface == nil ? -c.offsetX : 0
        c.contentLayer.frame = CGRect(x: x, y: 0, width: c.contentWidth, height: c.configuration.height)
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

    private func visibleFraction(of frame: CGRect, top: CGFloat, bottom: CGFloat) -> CGFloat {
        guard frame.height > 0 else { return 0 }
        return max(0, min(frame.maxY, bottom) - max(frame.minY, top)) / frame.height
    }
}
#endif
