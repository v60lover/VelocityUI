// FeedScrollView.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

/// How far outside the visible viewport a feed keeps content warm — measured, mounted, and
/// prefetched — before the user scrolls there. `.screens` scales automatically with
/// items-per-screen (grid/masonry-safe); `.items` is a fixed count, only correct when
/// items-per-screen is roughly constant.
public enum WarmWindow: Sendable, Equatable {
    /// Screens to warm ahead (`leading`) and behind (`trailing`) in the scroll direction.
    /// Fractional values allowed (e.g. `1.5`).
    case screens(leading: CGFloat, trailing: CGFloat)
    /// Item counts, symmetric around the visible range regardless of scroll direction.
    case items(ahead: Int, behind: Int)
}

/// CALayer-backed vertical feed scroll container.
///
/// Contract: `layoutSubviews` → `updateVisibleCells` is fully synchronous — zero `await`,
/// zero `Task` spawn, zero allocations in steady-state recycling.
///
/// `layer` is a plain CALayer; cell layers are direct sublayers. UIScrollView scrolls by
/// adjusting `bounds.origin` — no CAScrollLayer override needed.
@MainActor
public final class FeedScrollView<Item: Identifiable & Sendable>: UIScrollView, UIScrollViewDelegate where Item.ID: Sendable {

    // MARK: - Configuration

    /// Builds the DSL node tree for each item. Must be set before assigning `items`.
    public var cellBuilder: (@MainActor (Item) -> any RenderNode)?

    /// How far outside the visible viewport to keep content warm — screens (default) or items.
    /// Set at init; changing later requires a new FeedScrollView.
    public let warmWindow: WarmWindow

    /// How many items before the end of the list `onReachEnd` fires. Independent of
    /// `warmWindow`, so tuning the prefetch window can't silently move the page-load trigger.
    public let reachEndThreshold: Int

    /// Called when a user taps a cell. Receives the tapped item and its frame converted to
    /// **window coordinates** (`convert(_:to: nil)`, computed once at tap time) — ready to
    /// drive a zoom/preview transition without a caller-side coordinate conversion.
    public var onTap: (@MainActor (Item, CGRect) -> Void)?

    /// Called when a tap resolves to a per-node action-tagged fragment (deepest match wins for
    /// nested tags, e.g. an icon inside a tappable card). Receives the item, the tapped node's
    /// opaque action id, and its frame in window coordinates. A tap that lands on a tagged node
    /// invokes this instead of `onTap`, never both; a tap on an untagged region of the cell still
    /// fires `onTap` as before. `nil` (default) — an app that never sets this or never tags nodes
    /// via `.action(_:)` sees no behavior change from `onTap`.
    public var onNodeTap: (@MainActor (Item, ActionID, CGRect) -> Void)?

    /// Long-press that lands on nothing selectable. Internal placeholder; `ye8a.4` makes it public.
    var onNodeLongPress: (@MainActor (Item, ActionID?, CGRect) -> Void)?

    /// The active text selection (highlights, Copy menu). Idle unless the user long-presses text.
    let textSelection = TextSelectionController()

    /// VoiceOver label source for a visible cell's `UIAccessibilityElement`. `nil` (default)
    /// falls back to `String(describing:)`. Phase 1 only — full node-level labeling is out of
    /// scope here (see VelocityUI-ye8a.2). Named distinctly from `UIView.accessibilityLabel`
    /// (a plain `String?`, inherited via `UIScrollView`), which this does not override.
    public var cellAccessibilityLabel: ((Item) -> String)?

    /// Called when the visible trailing edge nears the end of the item list.
    /// Fired at most once per page; resets when `items.count` grows.
    public var onReachEnd: (@MainActor () async -> Void)?

    /// Opt-in: return a value whose change should invalidate the cached NodeTable for that ID.
    /// `nil` (default) rebuilds every NodeTable on `itemsDidChange`; non-nil skips
    /// `cellBuilder`+`flatten` for items whose signature is unchanged. Caller's contract: if
    /// `sig(a) == sig(b)` and `a.id == b.id`, then `flatten` must produce the same result for
    /// both — a violation causes stale UI, not a crash.
    public var itemSignature: ((Item) -> AnyHashable)? = nil

    /// Optional equality check for snapshot producers. Equal items keep their prior NodeTable
    /// even when the producer republishes the full item array.
    public var itemEquals: ((Item, Item) -> Bool)? = nil

    // MARK: - Items

    /// Does NOT diff/relayout synchronously on assignment. A burst of assignments within one
    /// display frame (e.g. token-by-token streaming) coalesces to exactly one `itemsDidChange`
    /// call, drained at the top of the next `layoutSubviews()` — see `_pendingItemsDiffBase`.
    public var items: [Item] = [] {
        didSet {
            if _pendingItemsDiffBase == nil {
                _pendingItemsDiffBase = oldValue
            }
            setNeedsLayout()
        }
    }

    /// The pre-burst `items` value to diff FROM once `layoutSubviews()` drains the coalesced
    /// update. Captured only on the first assignment of a burst so later assignments can't
    /// overwrite the true baseline. `nil` in steady state.
    var _pendingItemsDiffBase: [Item]?

    // MARK: - Dependencies

    let pipeline: RenderPipeline
    let workingRange: WorkingRange
    let differ: RenderDiffer
    let environment: RenderEnvironment

    /// Read-only view of the composition root.
    /// Exposed for external lifecycle coordination and test double injection.
    public var renderEnvironment: RenderEnvironment { environment }

    // MARK: - State

    /// NodeTables in display order. Parallel to `items`.
    var tables: [NodeTable] = []
    var documentRevisions: [Item.ID: UInt64] = [:]
    var documentTableIdentities: [Item.ID: (node: RetainedDocumentNode, layoutHash: Int, appearanceHash: Int)] = [:]
    var documentChangeStarts: [Item.ID: Int] = [:]
    var forceTableRebuild = false
    /// Absolute frames in scroll-content coordinates. Parallel to `items`.
    var resolvedFrames: [CGRect] = []
    /// Previous snapshot passed to RenderDiffer.
    var snapshot: LayoutSnapshot = LayoutSnapshot(tables: [])

    /// Indices whose heights are estimated (not yet confirmed by WorkingRange).
    /// `refineKnownFrames()` iterates this set; it is empty in steady state.
    var estimatedIndices: Set<Int> = []

    var visibleCells: [Int: RenderCell] = [:]

    /// Transparent view above the cell layers hosting the tap gesture recognizer and VoiceOver
    /// accessibility elements — bare CALayer cells carry neither on their own. Bare CALayers
    /// added via `layer.addSublayer` never participate in UIView hit-testing, so the overlay's
    /// z-order relative to them is cosmetically irrelevant (it paints nothing).
    let interactionOverlay = InteractionOverlay()

    /// Content-coordinate frame for each currently mounted index, snapshotted at the same
    /// mount/unmount/reposition sites `updateVisibleCells()` already has — not derived from
    /// live `resolvedFrames` at tap time. See `FeedScrollView+Accessibility.swift`.
    var frameMap: [Int: CGRect] = [:]

    /// One reused `UIAccessibilityElement` per mounted index. Only added/removed on
    /// mount/unmount; its frame is refreshed in place every layout pass in
    /// `syncInteractionOverlayFrame()`.
    var accessibilityElementsByIndex: [Int: UIAccessibilityElement] = [:]

    /// Set when a mount/unmount changed the accessible SET this pass — the next
    /// `flushAccessibilityElementsIfNeeded()` rebuilds `interactionOverlay.accessibilityElements`
    /// once instead of every frame.
    var _accessibilityElementsDirty = false

    /// Owns cell recycling (dequeue/returnToPool) — see `CellPool`.
    let cellPool: CellPool

    /// Owns media fan-out (spawnMediaFetches/buildSyncMap) — see `MediaDispatcher`.
    let mediaDispatcher: MediaDispatcher

    /// Leading index sent to pipeline on last boundary crossing.
    var lastNotifiedLeadingIndex: Int = -1

    /// Set when `workingRange.invalidateAll()` ran but the paired `RenderPipeline` invalidation
    /// hasn't been delivered yet. Consumed (read + cleared) by `notifyPipelineIfNeeded`, which
    /// passes it as `onIndexBoundary(invalidate:)` so invalidate-and-schedule-replacement is one
    /// ordered actor op instead of two racing Tasks.
    var _pendingPipelineInvalidation: Bool = false

    /// `.llmChat` tail-follow: index the reserved-height spacer's floor is measured from. `nil`
    /// only before the first `pinTailSpacer()` (or when `tailFollowMode == .off`). Once pinned it
    /// persists at that index until the next `pinTailSpacer()` re-pins it — it is not cleared when
    /// content outgrows the floor; `tailSpacerFloor`'s `max()` just makes it inert. Set only by
    /// `pinTailSpacer()` — see `FeedScrollView+TailFollow.swift`.
    var _tailSpacerPinIndex: Int?

    /// `.llmChat` tail-follow: whether the viewport currently tracks the content bottom as it
    /// grows. Starts `true` (mounts pinned to the latest turn); flips to `false` the moment
    /// `scrollViewDidScroll` sees the user pull away from bottom, and back to `true` once they
    /// scroll back within reach of it. See `FeedScrollView+TailFollow.swift`.
    var _isFollowingTail = true

    /// `.llmChat` tail-follow: per-feed spring state for the synchronous viewport follow path.
    var _followAnimator = FollowAnimator()

    /// Allocated lazily; its display link is invalidated on settle, touch, or teardown.
    var _tailFollowDisplayLink: TailFollowDisplayLinkDriver?

    /// `contentOffset.y` observed on the previous `layoutSubviews` pass. Compared against
    /// the current value each pass to derive `scrollDirection` from a real scroll metric.
    private var lastScrollOffsetY: CGFloat = 0

    /// Content-height growth that was withheld while an edge rubber-band (bounce) was active.
    /// `resolvedFrames` already reflects this growth — the tail keeps painting; this is only the
    /// portion not yet written to `contentSize.height`. Committed in one write once the scroll
    /// leaves the bounce region. Writing `contentSize.height` mid-bounce moves the animation's
    /// target and jumps the viewport, so the write is deferred, not the paint.
    var _deferredContentSizeDelta: CGFloat = 0

    /// Direction of travel along the scroll axis, from the sign of the `contentOffset.y` delta.
    /// Holds its last value at rest (avoids flicker at rubber-band edges). Threaded into
    /// `pipeline.onIndexBoundary(direction:)` so ahead/behind prefetch classification tracks
    /// actual travel direction.
    var scrollDirection: ScrollDirection = .down

    var lastLayoutWidth: CGFloat = 0
    /// False until the first `layoutSubviews` width transition has been handled. Distinguishes
    /// the initial `0 -> bounds.width` sentinel (nothing stale to evict) from a genuine width
    /// change (rotation/resize), where prior-width entries ARE stale.
    private var hasLaidOutOnce: Bool = false
    var reachEndFired: Bool = false

    /// Dynamic Type category threaded into every `flatten()` call. Initialized from the live
    /// trait environment at `init` so mount-time already reflects the system setting, rather
    /// than defaulting to `.unspecified` until the first change notification fires.
    var contentSizeCategory: VContentSizeCategory = .unspecified
    private let notificationCenter: NotificationCenter
    private var contentSizeCategoryObserver: NSObjectProtocol?

    /// Pre-allocated scratch buffer for the recycle loop — avoids a per-frame Array allocation.
    var _recycleBuffer: [Int] = []

    /// Largest raster-bearing-artifact count seen so far across a keep range (not item count —
    /// one item can own many artifacts); resizes `FrozenBitmapStore`'s byte budget once it grows.
    /// Tracked monotonically-up so a transient shrink (e.g. rotation) never shrinks the live
    /// budget mid-scroll and thrash-evicts blocks still inside the window.
    var _frozenBudgetWindowCount: Int = 0

    /// Pre-allocated scratch buffer for `refineKnownFrames` — avoids a fresh Set.union +
    /// Array.sorted allocation on every call while indices remain unrefined.
    var _refineIndexBuffer: [Int] = []

    /// Indices where the cell was mounted with applyLayout([]) during a WorkingRange miss.
    /// refineKnownFrames delivers real fragments and spawns media fetches when entries arrive.
    var _pendingFragmentIndices: Set<Int> = []

    /// Indices whose WorkingRange entry is valid but a raster-required fragment (text/table/math)
    /// missed BOTH `VisibleBlockStore` and `FrozenBitmapStore` — populated synchronously by
    /// `buildSyncMap(index:)`, drained by `requestRasterRepairIfNeeded()`. See VelocityUI-8otc.6.3.
    var _pendingRasterRepairIndices: Set<Int> = []

    /// The in-flight repair Task, if any — `requestRasterRepairIfNeeded()` won't spawn a second
    /// one while this is non-nil, so repeated layout passes during one repair coalesce into a
    /// single raster job per index instead of piling up duplicate work.
    var _repairTask: Task<Void, Never>?

    /// Mounted misses whose measure was dropped as stale, waiting out `repairRetryDelay` before
    /// being re-queued (see `scheduleStaleRepairRetry`).
    var _staleRepairRetryIndices: Set<Int> = []
    var _staleRepairRetryTask: Task<Void, Never>?

    var tableCache: [Item.ID: (sig: AnyHashable, table: NodeTable)] = [:]

    /// Placeholder height for items not yet measured by the pipeline.
    /// Affects the initial contentSize and the scroll distance to the first real layout.
    /// Tunable via init — useful when content is known to be significantly taller or shorter than 300 pt.
    public let estimatedItemHeight: CGFloat

    /// Vertical gap between adjacent cells in scroll-content coordinates.
    public let layoutSpacing: CGFloat

    /// Places every item's frame, and tells the scroll path what's visible and how tall the
    /// content is. Defaults to `VerticalLayoutProvider(spacing: layoutSpacing)` — same behavior
    /// as before this was added. Set at init, like `warmWindow` — doesn't change later.
    public let layoutProvider: any LayoutProvider

    /// Reserved-height tail spacer + scroll-to-bottom follow, for a top-down LLM-chat
    /// transcript. `.off` (default) — no behavior change. Set at init, like `warmWindow` —
    /// doesn't change later. See `FeedScrollView+TailFollow.swift`.
    public let tailFollowMode: TailFollowMode

    // MARK: - Test hooks

    /// Container for test-only observability/override state that can't live in
    /// `FeedScrollView+TestHooks.swift` as an extension (extensions forbid stored instance
    /// properties). Always present — see the type's own docstring for why it isn't `#if`-gated.
    let _testHooks = FeedScrollViewTestHooks()

    // MARK: - Init

    /// Designated init.
    ///
    /// - Parameters:
    ///   - environment: Composition root; only `textPool`, `layoutCache`, `dimensionCache` used here.
    ///   - warmWindow: How far outside the visible viewport to keep content warm. Defaults to
    ///     `.items(ahead: 10, behind: 3)`; `AsyncFeed` always passes its own default explicitly.
    ///   - reachEndThreshold: Items before list end that trigger `onReachEnd`.
    ///   - estimatedItemHeight: Placeholder height (pt) for unmeasured items.
    ///   - layoutSpacing: Vertical gap between cells (pt).
    ///   - layoutProvider: Places item frames and drives visibility/content-height. `nil`
    ///     (default) uses `VerticalLayoutProvider(spacing: layoutSpacing)`.
    ///   - tailFollowMode: Reserved-height tail spacer + scroll-to-bottom follow. `.off` default.
    ///   - notificationCenter: Source of `UIContentSizeCategory.didChangeNotification` for
    ///     Dynamic Type invalidation. Default `.default` is the one system-API singleton
    ///     exception in CLAUDE.md's no-singletons rule; tests inject a private instance.
    public init(
        environment: RenderEnvironment,
        frame: CGRect = .zero,
        warmWindow: WarmWindow = .items(ahead: 10, behind: 3),
        reachEndThreshold: Int = 3,
        estimatedItemHeight: CGFloat = 300,
        layoutSpacing: CGFloat = 8,
        layoutProvider: (any LayoutProvider)? = nil,
        tailFollowMode: TailFollowMode = .off,
        notificationCenter: NotificationCenter = .default
    ) {
        self.environment = environment
        self.warmWindow = warmWindow
        self.reachEndThreshold = reachEndThreshold
        self.estimatedItemHeight = estimatedItemHeight
        self.layoutSpacing = layoutSpacing
        self.layoutProvider = layoutProvider ?? VerticalLayoutProvider(spacing: layoutSpacing)
        self.tailFollowMode = tailFollowMode
        self.notificationCenter = notificationCenter
        self.pipeline = RenderPipeline(
            textPool: environment.textPool,
            layoutCache: environment.layoutCache,
            imageActor: environment.imageActor,
            frozenBitmapStore: environment.frozenBitmapStore,
            highlightRegistry: environment.highlightRegistry,
            formulaCache: environment.formulaCache,
            mathFontProvider: environment.mathFontProvider,
            codeBodyRetokenizeObserver: environment.codeBodyRetokenizeObserver,
            rasterDiagnosticsObserver: environment.rasterDiagnosticsObserver
        )
        self.workingRange = WorkingRange()
        self.differ = RenderDiffer(dimensionCache: environment.dimensionCache)
        self.cellPool = CellPool(placeholderRenderer: environment.placeholderRenderer)
        self.mediaDispatcher = MediaDispatcher(
            imageActor: environment.imageActor,
            visibleBlockStore: environment.visibleBlockStore,
            frozenBitmapStore: environment.frozenBitmapStore,
            hotBlockRasterizerStore: environment.hotBlockRasterizerStore,
            contentDeliveryObserver: environment.contentDeliveryObserver,
            rasterDiagnosticsObserver: environment.rasterDiagnosticsObserver
        )
        super.init(frame: frame)
        showsVerticalScrollIndicator = true
        showsHorizontalScrollIndicator = false
        // Self-delegate purely to catch bounce/deceleration end (the deferred-contentSize flush,
        // below). VelocityUI otherwise makes no use of the scroll delegate.
        delegate = self
        addSubview(interactionOverlay)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTapGesture(_:)))
        interactionOverlay.addGestureRecognizer(tap)

        let codePan = HorizontalCodePanRecognizer(target: self, action: #selector(handleCodePan(_:)))
        codePan.hitTest = { [weak self] point in self?.resolveCodeBodyTarget(at: point) != nil }
        codePan.delegate = codePanDirectionDelegate
        addGestureRecognizer(codePan)
        // The feed's own vertical pan always waits for ours to fail or succeed first -- the
        // standard nested-scroll-direction technique.
        panGestureRecognizer.require(toFail: codePan)
        codePanDirectionDelegate.isBlocked = { [weak self] in self?.textSelection.isActive == true }
        installTextSelection()

        contentSizeCategory = VContentSizeCategory(traitCollection.preferredContentSizeCategory)
        // queue: nil — the OS always posts this on main, keeping delivery synchronous and
        // consistent with "scroll path never awaits".
        contentSizeCategoryObserver = notificationCenter.addObserver(
            forName: UIContentSizeCategory.didChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            // Extracted here (nonisolated) rather than inside MainActor.assumeIsolated below:
            // Swift 6 region isolation rejects sending the non-Sendable Notification across the
            // hop, but the extracted Sendable value crosses fine.
            let uiCategory = note.userInfo?[UIContentSizeCategory.newValueUserInfoKey] as? UIContentSizeCategory
            guard let self else { return }
            MainActor.assumeIsolated { self.handleContentSizeCategoryChange(uiCategory: uiCategory) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("use init(environment:frame:)") }

    deinit {
        // deinit isn't a recycle path — visibleCells never pass through returnToPool, so their
        // decode Tasks are cancelled here instead. assumeIsolated is safe: this type is
        // @MainActor, so deinit always runs on main.
        MainActor.assumeIsolated {
            for cell in visibleCells.values { cell.cancelPendingMedia() }
            if let contentSizeCategoryObserver {
                notificationCenter.removeObserver(contentSizeCategoryObserver)
            }
            // Otherwise a running momentum/spring animation keeps its CADisplayLink scheduled on
            // the run loop past this view's lifetime — the proxy is the only thing it retains
            // (see CodeBodyScrollDisplayLinkProxy), but the run loop itself keeps ticking.
            codeBodyScrollAnimator.cancelInFlightWork()
            _tailFollowDisplayLink?.cancel()
        }
    }

    // MARK: - Dynamic Type

    /// Reads the new category from the notification's payload rather than unconditionally
    /// re-reading `traitCollection.preferredContentSizeCategory` — this is what makes it testable
    /// without a real trait-collection override; falls back to the live trait if payload is missing.
    private func handleContentSizeCategoryChange(uiCategory: UIContentSizeCategory?) {
        let newCategory = VContentSizeCategory(uiCategory ?? traitCollection.preferredContentSizeCategory)
        guard newCategory != contentSizeCategory else { return }
        contentSizeCategory = newCategory
        // itemSignature's cached tables were flattened at the old category and don't encode it,
        // so clear the cache to force every item back through flatten() at the new category.
        tableCache.removeAll(keepingCapacity: true)
        documentRevisions.removeAll(keepingCapacity: true)
        documentTableIdentities.removeAll(keepingCapacity: true)
        environment.streamingDeliveryCoordinator.resetRevisions()
        forceTableRebuild = true
        itemsDidChange(from: items)
    }

    /// `init(frame:)` builds this view before UIKit attaches it to a window, so
    /// `traitCollection` at construction reflects the process default, not the live setting.
    /// Re-derives the category at the first reliable read point (window attach).
    override public func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        handleContentSizeCategoryChange(uiCategory: traitCollection.preferredContentSizeCategory)
    }

    // MARK: - Layout

    override public func layoutSubviews() {
        super.layoutSubviews()

        // Commit any height growth withheld during an edge bounce, now that the bounce has
        // settled — before anything below reads or writes contentSize this pass. The bounce
        // animation already drives a layoutSubviews pass every frame, so relying on it (rather
        // than forcing extra passes with setNeedsLayout) is what keeps the main thread free —
        // forcing layout here would starve the deceleration and hang at the edge.
        flushDeferredContentSizeIfNeeded()

        // Drain any coalesced `items` burst first — refineKnownFrames/updateVisibleCells below
        // read state that only itemsDidChange updates. itemsDidChange clears
        // _pendingItemsDiffBase itself, so this can't double-drain.
        if let base = _pendingItemsDiffBase {
            itemsDidChange(from: base)
        }

        let offsetY = contentOffset.y
        if offsetY != lastScrollOffsetY {
            scrollDirection = offsetY > lastScrollOffsetY ? .down : .up
            lastScrollOffsetY = offsetY
        }

        let w = bounds.width
        if w > 0, w != lastLayoutWidth {
            let isFirstLayout = !hasLaidOutOnce
            lastLayoutWidth = w
            hasLaidOutOnce = true
            handleWidthChange(isFirstLayout: isFirstLayout)
        }

        refineKnownFrames()
        revalidateTextSelection()
        applyTailFollowIfNeeded()
        let visRange = updateVisibleCells()
        syncInteractionOverlayFrame()
        notifyPipelineIfNeeded()
        requestRasterRepairIfNeeded()
        checkReachEnd(visRange: visRange)
    }

    // MARK: - Scroll-settle delegate (deferred contentSize flush)

    /// The reliable "edge rubber-band has settled" signal. Commit the withheld growth in one write
    /// here — a single flush, not the per-frame `setNeedsLayout` that would starve the bounce
    /// animation and hang the edge. `layoutSubviews`' own flush covers the streaming-active case;
    /// this covers a settle with no token arriving to drive a layout pass.
    public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        flushDeferredContentSizeIfNeeded()
    }

    /// Finger lifted without a subsequent deceleration (released at rest) — same one-shot flush.
    public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { flushDeferredContentSizeIfNeeded() }
    }

    /// `.llmChat` tail-follow: forwards to `updateTailFollowFromUserScroll()` in
    /// `FeedScrollView+TailFollow.swift` — the non-`@objc` body, factored out since extensions of
    /// a generic class can't declare `@objc` members themselves.
    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateTailFollowFromUserScroll()
    }

    /// The scroll pan refuses to begin while a text selection is active.
    public override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer, textSelection.isActive { return false }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    // MARK: - Tap handling

    @objc private func handleTapGesture(_ gesture: UITapGestureRecognizer) {
        // UIScrollView: bounds.origin = contentOffset, so gesture.location(in:) is already content-space.
        handleTap(at: gesture.location(in: self))
    }

    /// Non-`@objc` body of the tap handler — a plain internal method so tests can drive tap
    /// resolution without synthesizing a real `UITapGestureRecognizer`.
    func handleTap(at contentPoint: CGPoint) {
        if textSelection.isActive {
            textSelection.handleTap(at: contentPoint)
            return
        }
        guard let index = resolveTappedIndex(at: contentPoint), index < items.count,
              let contentFrame = frameMap[index] else { return }
        if let hit = resolveTappedAction(at: contentPoint, in: index) {
            onNodeTap?(items[index], hit.actionID, convert(hit.rect, to: nil))
            return
        }
        let windowFrame = convert(contentFrame, to: nil)
        onTap?(items[index], windowFrame)
    }

    // MARK: - Code body horizontal scroll

    /// Strong owner of `codePan.delegate` (`UIGestureRecognizer.delegate` is `weak`).
    private let codePanDirectionDelegate = HorizontalCodePanDirectionDelegate()

    /// Drives momentum/edge-spring for the code body a `HorizontalCodePanRecognizer` drag is
    /// currently scrolling. Per-feed state, same lifetime category as `cellPool`/`mediaDispatcher`.
    let codeBodyScrollAnimator = CodeBodyScrollAnimator()

    /// Finds the resident code body (if any) under `contentPoint` (content-space, matching
    /// `handleTap`'s convention). Cell-local conversion mirrors `Fragment.frame`'s coordinate
    /// space, which is what `RenderCell.codeBodyIdentity(at:)` expects.
    private func resolveCodeBodyTarget(at contentPoint: CGPoint) -> (cell: RenderCell, identity: RenderCell.LayerIdentity)? {
        for (index, cell) in visibleCells {
            guard index < resolvedFrames.count else { continue }
            let frame = resolvedFrames[index]
            guard frame.contains(contentPoint) else { continue }
            let local = CGPoint(x: contentPoint.x - frame.minX, y: contentPoint.y - frame.minY)
            guard let identity = cell.codeBodyIdentity(at: local) else { return nil }
            return (cell, identity)
        }
        return nil
    }

    @objc private func handleCodePan(_ gesture: HorizontalCodePanRecognizer) {
        switch gesture.state {
        case .began:
            if let target = resolveCodeBodyTarget(at: gesture.location(in: self)),
               let itemID = target.cell.currentItemID {
                codeBodyScrollAnimator.beginDrag(cell: target.cell, identity: target.identity, itemID: itemID)
            }
            applyCodePanTranslation(gesture)
        case .changed:
            applyCodePanTranslation(gesture)
        case .ended:
            codeBodyScrollAnimator.endDrag(gestureVelocity: gesture.velocity(in: self).x)
        case .cancelled:
            codeBodyScrollAnimator.cancelDrag()
        default:
            break
        }
    }

    private func applyCodePanTranslation(_ gesture: HorizontalCodePanRecognizer) {
        let dx = gesture.translation(in: self).x
        gesture.setTranslation(.zero, in: self)
        codeBodyScrollAnimator.dragBy(dx: dx)
    }

    // MARK: - Teardown

    /// Cancels all in-flight decode tasks on visible cells and the pipeline's
    /// prefetch task. Safe to call before the view is removed from its parent.
    public func cancelInFlightWork() {
        for cell in visibleCells.values { cell.cancelPendingMedia() }
        codeBodyScrollAnimator.cancelInFlightWork()
        let pipeline = self.pipeline
        Task { await pipeline.markInvalidated() }
        _repairTask?.cancel()
        _repairTask = nil
    }
}
#endif
