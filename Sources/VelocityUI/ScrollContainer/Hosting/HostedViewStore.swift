// HostedViewStore.swift

#if canImport(UIKit)
import UIKit

/// Receives a nudge when the store built, parked or dropped one of its views.
@MainActor
protocol HostedViewOwner: AnyObject {
    func hostedViewsDidChange()
}

/// Owns every live `HostingNode` view of one `RenderEnvironment`.
///
/// - At most `capacity` views are attached at once, handed out by visible fraction.
/// - A view that leaves the screen is parked (detached, kept alive) so returning to the same
///   post shows the same view with its state; at most `parkingCapacity` stay parked.
/// - `commit()` builds at most one view and drops at most one per frame, driven by a display
///   link that runs only while work is pending.
/// - Views never move between keys, so one post never shows another post's view.
@MainActor
public final class HostedViewStore {
    public nonisolated let capacity: Int
    public nonisolated let parkingCapacity: Int

    final class Entry {
        var content: HostedContentBox
        var appearanceHash: Int
        var view: UIView?
        var attached = false
        var fraction: CGFloat = 0
        var lastUse = 0
        weak var owner: (any HostedViewOwner)?

        init(content: HostedContentBox, appearanceHash: Int) {
            self.content = content
            self.appearanceHash = appearanceHash
        }
    }

    var entries: [BlockKey: Entry] = [:]
    var buildQueue: Set<BlockKey> = []
    var teardownQueue: [UIView] = []
    /// Views whose content opted into reuse, waiting for another post with the same reuse id.
    var reusePool: [String: [UIView]] = [:]
    var clock = 0
    /// Owners whose view was parked mid-request; told on the next commit so a request never re-enters a sync.
    private var ownersToNotify: [ObjectIdentifier: () -> Void] = [:]
    private(set) var buildCount = 0
    var isBackgrounded = false
    nonisolated let usesDisplayLink: Bool
    var commitLink: CommitLink?
    nonisolated(unsafe) private var tokens: [NSObjectProtocol] = []
    private nonisolated let center: NotificationCenter

    public nonisolated convenience init(
        capacity: Int = 3, parkingCapacity: Int = 8, notificationCenter: NotificationCenter = .default
    ) {
        self.init(capacity: capacity, parkingCapacity: parkingCapacity,
                  notificationCenter: notificationCenter, usesDisplayLink: true)
    }

    /// - Parameter usesDisplayLink: false in tests, which call `commit()` themselves.
    nonisolated init(capacity: Int, parkingCapacity: Int, notificationCenter: NotificationCenter, usesDisplayLink: Bool) {
        self.capacity = max(1, capacity)
        self.parkingCapacity = max(0, parkingCapacity)
        self.usesDisplayLink = usesDisplayLink
        self.center = notificationCenter
        let names: [(Notification.Name, @MainActor (HostedViewStore) -> Void)] = [
            (UIApplication.didReceiveMemoryWarningNotification, { $0.dropParked() }),
            (UIApplication.didEnterBackgroundNotification, { $0.isBackgrounded = true; $0.dropParked() }),
            (UIApplication.willEnterForegroundNotification, { $0.isBackgrounded = false; $0.setNeedsCommit() }),
        ]
        tokens = names.map { name, action in
            notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { action(self) } }
            }
        }
    }

    deinit {
        for token in tokens { center.removeObserver(token) }
    }

    // MARK: - Owner API

    /// The attached view for `key`, or nil while it waits for a build or a free slot. Applies a
    /// changed content value through `update(_:)`, rebuilding when that returns false.
    func request(
        _ key: BlockKey, content: HostedContentBox, appearanceHash: Int, fraction: CGFloat,
        owner: any HostedViewOwner
    ) -> UIView? {
        clock &+= 1
        let entry = entries[key] ?? {
            let e = Entry(content: content, appearanceHash: appearanceHash)
            entries[key] = e
            return e
        }()
        entry.owner = owner
        entry.fraction = fraction
        entry.lastUse = clock
        if entry.appearanceHash != appearanceHash {
            entry.content = content
            entry.appearanceHash = appearanceHash
            if let view = entry.view, !content.update(view) { discardView(of: entry) }
        }
        if entry.view == nil {
            if hasRoom(for: entry) {
                buildQueue.insert(key)
                setNeedsCommit()
            }
            return nil
        }
        if !entry.attached {
            guard makeRoom(for: entry) else { return nil }
            entry.attached = true
        }
        return entry.view
    }

    /// The slot left the screen: detach its view and keep it parked for a return.
    func release(_ key: BlockKey) {
        buildQueue.remove(key)
        guard let entry = entries[key] else { return }
        entry.attached = false
        entry.fraction = 0
        entry.view?.removeFromSuperview()
        if entry.view == nil { entries[key] = nil }
        trimParking()
    }

    var attachedCount: Int { entries.values.reduce(0) { $0 + ($1.attached ? 1 : 0) } }
    var parkedCount: Int { entries.values.reduce(0) { $0 + ($1.view != nil && !$1.attached ? 1 : 0) } }

    // MARK: - Commit (once per frame)

    func setNeedsCommit() {
        guard usesDisplayLink else { return }
        if commitLink == nil { commitLink = CommitLink { [weak self] in self?.commit() } }
        commitLink?.setRunning(true)
    }

    /// Builds the most visible waiting view and drops one released view.
    func commit() {
        if !teardownQueue.isEmpty { teardownQueue.removeFirst() }
        if !isBackgrounded, let key = nextBuild(), let entry = entries[key] {
            buildQueue.remove(key)
            entry.view = reusedView(for: entry.content) ?? {
                buildCount += 1
                return entry.content.makeView()
            }()
            entry.owner?.hostedViewsDidChange()
        }
        let notify = ownersToNotify.values
        ownersToNotify.removeAll()
        notify.forEach { $0() }
        if buildQueue.isEmpty && teardownQueue.isEmpty && ownersToNotify.isEmpty { commitLink?.setRunning(false) }
    }

    private func nextBuild() -> BlockKey? {
        // Ties go to the earliest request of the pass, i.e. the view nearest the top.
        var best: (key: BlockKey, fraction: CGFloat, lastUse: Int)?
        for key in buildQueue {
            guard let e = entries[key], e.view == nil, hasRoom(for: e) else { continue }
            if let b = best, e.fraction < b.fraction || (e.fraction == b.fraction && e.lastUse >= b.lastUse) { continue }
            best = (key, e.fraction, e.lastUse)
        }
        return best?.key
    }

    // MARK: - Budget

    private func hasRoom(for entry: Entry) -> Bool {
        attachedCount < capacity || leastVisibleAttached(below: entry.fraction) != nil
    }

    /// Frees an attached slot for `entry` by parking a less visible view, if needed.
    private func makeRoom(for entry: Entry) -> Bool {
        if attachedCount < capacity { return true }
        guard let victim = leastVisibleAttached(below: entry.fraction) else { return false }
        victim.attached = false
        victim.view?.removeFromSuperview()
        if let owner = victim.owner {
            ownersToNotify[ObjectIdentifier(owner)] = { [weak owner] in owner?.hostedViewsDidChange() }
            setNeedsCommit()
        }
        trimParking()
        return true
    }

    private func leastVisibleAttached(below fraction: CGFloat) -> Entry? {
        var best: Entry?
        for e in entries.values where e.attached && e.fraction < fraction {
            if best == nil || e.fraction < best!.fraction { best = e }
        }
        return best
    }

    private func trimParking() {
        while parkedCount > parkingCapacity {
            guard let (key, oldest) = entries.filter({ $0.value.view != nil && !$0.value.attached })
                .min(by: { $0.value.lastUse < $1.value.lastUse }) else { return }
            if let id = oldest.content.reuseID, let view = oldest.view,
               reusePool[id, default: []].count < parkingCapacity {
                view.removeFromSuperview()
                reusePool[id, default: []].append(view)
                oldest.view = nil
            } else {
                discardView(of: oldest)
            }
            entries[key] = nil
        }
    }

    /// A pooled view reset for `content`, or nil when none fits.
    private func reusedView(for content: HostedContentBox) -> UIView? {
        guard let id = content.reuseID, let view = reusePool[id]?.popLast() else { return nil }
        content.reset(view)
        guard content.update(view) else {
            teardownQueue.append(view)
            return nil
        }
        return view
    }

    var pooledCount: Int { reusePool.values.reduce(0) { $0 + $1.count } }

    private func discardView(of entry: Entry) {
        guard let view = entry.view else { return }
        view.removeFromSuperview()
        entry.view = nil
        entry.attached = false
        teardownQueue.append(view)
        setNeedsCommit()
    }

    /// Memory warning or background: parked views go; attached ones stay on screen.
    func dropParked() {
        for (key, e) in entries where e.view != nil && !e.attached {
            discardView(of: e)
            entries[key] = nil
        }
        for views in reusePool.values { teardownQueue.append(contentsOf: views) }
        reusePool.removeAll()
        if !teardownQueue.isEmpty { setNeedsCommit() }
    }
}
#endif
