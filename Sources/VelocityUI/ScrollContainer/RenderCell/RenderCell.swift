// RenderCell.swift

#if canImport(UIKit)
import UIKit

// MARK: - CellKind

enum CellKind: Hashable, Sendable {
    case standard
}

// MARK: - MediaHandle

/// Cancellable token wrapping the Task fetching one fragment's image.
final class MediaHandle: Sendable {
    private let task: Task<Void, Never>

    init(task: Task<Void, Never>) {
        self.task = task
    }

    public func cancel() {
        task.cancel()
    }

    public var isCancelled: Bool { task.isCancelled }
}

// MARK: - RenderCell

/// CALayer-backed cell with two-phase commit: `applyLayout` sets geometry synchronously on the
/// hot path, `applyContent` paints media asynchronously once decoded. Layer tree: a
/// placeholder gradient and a content layer (fragment sublayers keyed by id), opacity-swapped
/// once all media loads.
@MainActor
final class RenderCell {
    enum LayerIdentity: Hashable {
        case block(BlockID)
        case positional(Int)
    }

    public let layer = CALayer()
    private let placeholderLayer: CAGradientLayer
    let contentLayer = CALayer()

    /// Set at init; stored as let so future per-kind pools can dispatch on this value.
    let kind: CellKind

    /// Produces each image fragment's first-paint placeholder. Callers that own a
    /// `RenderEnvironment` should pass `environment.placeholderRenderer` to keep strategy in sync.
    let placeholderRenderer: any PlaceholderRenderer

    /// Layers follow an explicit block identity through insertions; positional fragments retain
    /// the legacy node-index identity.
    var sublayers: [LayerIdentity: CALayer] = [:]
    /// One stacked CALayer per tile of a tall paragraph's `TiledLayerContent`, inside the
    /// fragment's own sublayer -- see `RenderCell+TileChunks.swift`.
    var tileChunkSublayers: [LayerIdentity: [CALayer]] = [:]
    private var tiledContentByFragmentID: [Int: TiledLayerContent] = [:]
    /// Object identities are enough to detect a new immutable raster without retaining it twice.
    private var appliedRasterIdentityByFragmentID: [Int: ObjectIdentifier] = [:]
    var layerIdentityByFragmentID: [Int: LayerIdentity] = [:]
    private var backgroundByIdentity: [LayerIdentity: RoundedBackgroundDescriptor] = [:]
    /// Ordered frame metadata survives while offscreen block layers are released.
    /// It lets the scroll path find the next resident span without recreating the full cell.
    private var blockFragments: [Fragment] = []
    /// One non-overlapping search frame per logical block.
    private var blockFrames: [CGRect] = []
    /// `blockFragments` index range each `blockFrames` entry expands to.
    private var blockFragmentRanges: [Range<Int>] = []
    private var activeBlockFragmentIDs: Set<Int> = []
    private var mediaFragmentIDs: Set<Int> = []
    /// Fragment ids whose sublayer currently shows a decode-guaranteed thumbnail/BlurHash
    /// placeholder (as opposed to real content or the systemGray5 tint). Consulted by
    /// applyContent to report which physics-fallback path a real-image delivery replaced.
    private var placeholderPaintedFragmentIDs: Set<Int> = []
    /// Video hosts by fragment id; each lives inside its fragment's sublayer.
    var videoHosts: [Int: VideoCellHost] = [:]
    /// Set by the pool on dequeue; hosts register with it from the visibility pass.
    weak var videoController: VideoController?
    /// GIF hosts by fragment id; each lives inside its fragment's sublayer.
    var gifHosts: [Int: GIFCellHost] = [:]
    /// Set by the pool on dequeue; hosts register with it from the visibility pass.
    weak var gifPlayback: GIFPlaybackDriver?
    /// Live-layer hosts by fragment id; each lives inside its fragment's sublayer.
    var liveHosts: [Int: LiveCellHost] = [:]
    /// Set by the pool on dequeue; hosts register with it from the visibility pass.
    weak var liveLayers: LiveLayerController?
    /// Set by the pool on dequeue; nil draws icons uncached.
    weak var iconRasters: IconRasterCache?
    /// Pixel density for icon rasters; set by the container on dequeue.
    var displayScale: CGFloat = 1
    /// The icon each layer currently shows, so an unchanged icon is not redrawn.
    var iconByIdentity: [LayerIdentity: IconDescriptor] = [:]
    private(set) var mediaHandles: [MediaHandle] = []
    private(set) var mediaHandlesByFragmentID: [Int: [MediaHandle]] = [:]
    /// The image fetch (url + size) last started per fragment. Cleared with the fragment's handles.
    private var imageFetchKeys: [Int: AnyHashable] = [:]
    /// Fragments whose image fetch has not returned yet.
    private var imageFetchesInFlight: Set<Int> = []
    /// Sticky true once all media has loaded for the current item; cleared on cross-item recycle.
    private var allMediaLoaded = false
    private(set) var currentItemID: AnyHashable?
    /// Set by `prepareForReuse`'s cross-item branch; forces `applyLayout`'s next call to run the
    /// full id-diff prune unconditionally, since a same-count id-set change (e.g. an image-only
    /// cell recycled into an image+text cell) can't be caught by a count comparison alone.
    private var needsSublayerReconcile = false

    enum ContentUpdatePolicy {
        case authoritative
        case incremental
    }

    init(kind: CellKind = .standard, placeholderRenderer: any PlaceholderRenderer = DefaultPlaceholderRenderer()) {
        self.kind = kind
        self.placeholderRenderer = placeholderRenderer
        let gradient = CAGradientLayer()
        gradient.colors = [UIColor.systemGray5.cgColor, UIColor.systemGray6.cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        placeholderLayer = gradient

        layer.masksToBounds = false
        contentLayer.masksToBounds = false
        contentLayer.opacity = 0

        layer.addSublayer(placeholderLayer)
        layer.addSublayer(contentLayer)

        layer.actions = [
            "position":  NSNull(),
            "bounds":    NSNull(),
            "opacity":   NSNull(),
            "sublayers": NSNull(),
        ]

        #if DEBUG
        assert(layer.actions?["position"] is NSNull,
            "cell.layer must suppress 'position' implicit animation — do not remove from layer.actions")
        assert(layer.actions?["bounds"] is NSNull,
            "cell.layer must suppress 'bounds' implicit animation — do not remove from layer.actions")
        assert(layer.actions?["opacity"] is NSNull,
            "cell.layer must suppress 'opacity' implicit animation — do not remove from layer.actions")
        assert(layer.actions?["sublayers"] is NSNull,
            "cell.layer must suppress 'sublayers' implicit animation — do not remove from layer.actions")
        #endif
    }

    // MARK: - Lifecycle

    /// Same item: cancel pending fetches only, contents stay. Cross item: also hard-cut
    /// contents/background and reset opacities (stale content from another item is a privacy
    /// bug). Cross-item recycle keeps the sublayer CALayer instances rather than reallocating
    /// them — `applyLayout` re-derives each cleared layer's content on the next call.
    public func prepareForReuse(for newItemID: AnyHashable) {
        let isSameItem = (currentItemID == newItemID)

        mediaHandles.forEach { $0.cancel() }
        mediaHandles.removeAll(keepingCapacity: true)
        for handles in mediaHandlesByFragmentID.values { handles.forEach { $0.cancel() } }
        mediaHandlesByFragmentID.removeAll(keepingCapacity: true)
        imageFetchKeys.removeAll(keepingCapacity: true)
        imageFetchesInFlight.removeAll(keepingCapacity: true)

        if !isSameItem {
            resetVideoHostsForNewItem()
            resetGIFHostsForNewItem()
            resetLiveHostsForNewItem()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for sub in sublayers.values {
                sub.contents = nil
                sub.backgroundColor = nil
                sub.removeAnimation(forKey: Self.nodeAnimationKey)
            }
            for layers in tileChunkSublayers.values { layers.forEach { $0.contents = nil } }
            mediaFragmentIDs.removeAll(keepingCapacity: true)
            placeholderPaintedFragmentIDs.removeAll(keepingCapacity: true)
            blockFragments.removeAll(keepingCapacity: true)
            blockFrames.removeAll(keepingCapacity: true)
            blockFragmentRanges.removeAll(keepingCapacity: true)
            activeBlockFragmentIDs.removeAll(keepingCapacity: true)
            backgroundByIdentity.removeAll(keepingCapacity: true)
            iconByIdentity.removeAll(keepingCapacity: true)
            tiledContentByFragmentID.removeAll(keepingCapacity: true)
            appliedRasterIdentityByFragmentID.removeAll(keepingCapacity: true)
            placeholderLayer.opacity = 1
            contentLayer.opacity = 0
            CATransaction.commit()
            allMediaLoaded = false
            needsSublayerReconcile = true
        }

        currentItemID = newItemID
    }

    // MARK: - Layout (synchronous — must never await)

    /// Geometry phase. Hot-path contract: zero allocation in steady-state recycling (sublayer reuse).
    /// Prunes sublayers for fragments no longer present so Phase 2+ re-measures don't leave orphans.
    func applyLayout(_ fragments: [Fragment]) {
        applyLayout(fragments, synchronousContent: [:])
    }

    /// Geometry phase with optional synchronous content paint: image fragments whose id is in
    /// `synchronousContent` get their decoded CGImage applied inline (no Task, no fade, no gray
    /// tint), and if every image fragment is covered, contentLayer is revealed immediately.
    func applyLayout(_ fragments: [Fragment], synchronousContent: [Int: CGImage]) {
        applyLayout(fragments, synchronousContent: synchronousContent, tiledContent: [:])
    }

    func missingRasterFragments(in fragments: [Fragment]) -> [Fragment] {
        fragments.filter { fragment in
            guard activeBlockFragmentIDs.contains(fragment.id) else { return false }
            guard case .text = fragment.content else { return false }
            let identity = layerIdentity(for: fragment)
            let hasTiles = tileChunkSublayers[identity]?.contains { $0.contents != nil } ?? false
            return sublayers[identity]?.contents == nil && !hasTiles
        }
    }

    func applyLayout(
        _ fragments: [Fragment],
        synchronousContent: [Int: CGImage],
        tiledContent: [Int: TiledLayerContent],
        contentUpdatePolicy: ContentUpdatePolicy = .authoritative
    ) {
        let cellBounds = CGRect(origin: .zero, size: layer.bounds.size)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // Guard: skip CA needsLayout pipeline when bounds are unchanged
        if placeholderLayer.bounds.size != cellBounds.size {
            placeholderLayer.frame = cellBounds
            contentLayer.frame = cellBounds
        }

        // Prune sublayers no longer in the fragment set. Skip the id-diff (and its Set alloc)
        // unless forced by needsSublayerReconcile or the count strictly shrinks.
        if needsSublayerReconcile || sublayers.count > fragments.count {
            let incomingIdentities = Set(fragments.map(layerIdentity(for:)))
            let incomingIDs = Set(fragments.map(\.id))
            for identity in sublayers.keys.filter({ !incomingIdentities.contains($0) }) {
                sublayers[identity]?.removeFromSuperlayer()
                sublayers.removeValue(forKey: identity)
                tileChunkSublayers.removeValue(forKey: identity)?.forEach { $0.removeFromSuperlayer() }
                backgroundByIdentity.removeValue(forKey: identity)
                iconByIdentity.removeValue(forKey: identity)
                let removedIDs = layerIdentityByFragmentID.keys.filter { layerIdentityByFragmentID[$0] == identity }
                for id in removedIDs {
                    dropVideoHost(id)
                    dropGIFHost(id)
                    dropLiveHost(id)
                    layerIdentityByFragmentID.removeValue(forKey: id)
                    mediaFragmentIDs.remove(id)
                    placeholderPaintedFragmentIDs.remove(id)
                    appliedRasterIdentityByFragmentID.removeValue(forKey: id)
                }
            }
            let inactiveIDs = layerIdentityByFragmentID.keys.filter { !incomingIDs.contains($0) }
            for id in inactiveIDs {
                dropVideoHost(id)
                dropGIFHost(id)
                dropLiveHost(id)
                layerIdentityByFragmentID.removeValue(forKey: id)
                mediaFragmentIDs.remove(id)
                placeholderPaintedFragmentIDs.remove(id)
                appliedRasterIdentityByFragmentID.removeValue(forKey: id)
            }
            needsSublayerReconcile = false
        }

        for fragment in fragments {
            let identity = layerIdentity(for: fragment)
            layerIdentityByFragmentID[fragment.id] = identity
            dropStaleVideoHost(for: fragment)
            dropStaleGIFHost(for: fragment)
            dropStaleLiveHost(for: fragment)
            let sub: CALayer
            if let existing = sublayers[identity] {
                sub = existing
            } else {
                let l = CALayer()
                l.masksToBounds = false
                l.cornerRadius = 0
                contentLayer.addSublayer(l)
                sublayers[identity] = l
                sub = l
            }

            // Classify on EVERY iteration — handles id-reuse across content types so
            // mediaFragmentIDs never becomes stale relative to the current fragment set.
            if case .image(let descriptor) = fragment.content {
                tileChunkSublayers.removeValue(forKey: identity)?.forEach { $0.removeFromSuperlayer() }
                tiledContentByFragmentID.removeValue(forKey: fragment.id)
                if let image = synchronousContent[fragment.id] {
                    // Sync paint: image is already decoded — set contents inline.
                    // No gray tint (image is present), no CATransition (no delay to mask).
                    sub.contents = image
                    appliedRasterIdentityByFragmentID[fragment.id] = ObjectIdentifier(image)
                    sub.backgroundColor = nil
                    placeholderPaintedFragmentIDs.remove(fragment.id)
                } else if sub.contents == nil {
                    if let placeholder = decodePlaceholder(descriptor, targetSize: fragment.frame.size) {
                        // Decode-guaranteed first paint: thumbnail/BlurHash decoded synchronously.
                        // No gray tint — a real applyContent delivery later crossfades over this.
                        sub.contents = placeholder
                        sub.backgroundColor = nil
                        placeholderPaintedFragmentIDs.insert(fragment.id)
                    } else {
                        // Gray placeholder tint only while no content is loaded
                        sub.backgroundColor = UIColor.systemGray5.cgColor
                    }
                }
                mediaFragmentIDs.insert(fragment.id)
            } else if case .icon(let descriptor) = fragment.content {
                tileChunkSublayers.removeValue(forKey: identity)?.forEach { $0.removeFromSuperlayer() }
                tiledContentByFragmentID.removeValue(forKey: fragment.id)
                appliedRasterIdentityByFragmentID.removeValue(forKey: fragment.id)
                paintIcon(descriptor, identity: identity, into: sub)
                mediaFragmentIDs.remove(fragment.id)
                placeholderPaintedFragmentIDs.remove(fragment.id)
            } else if case .roundedBackground(let descriptor) = fragment.content {
                tileChunkSublayers.removeValue(forKey: identity)?.forEach { $0.removeFromSuperlayer() }
                tiledContentByFragmentID.removeValue(forKey: fragment.id)
                appliedRasterIdentityByFragmentID.removeValue(forKey: fragment.id)
                if backgroundByIdentity[identity] != descriptor || sub.contents == nil {
                    sub.contents = rasterizeRoundedBackground(cornerRadius: descriptor.cornerRadius, color: descriptor.color)
                    sub.contentsCenter = roundedBackgroundContentsCenter(cornerRadius: descriptor.cornerRadius)
                    backgroundByIdentity[identity] = descriptor
                }
                sub.backgroundColor = nil
                mediaFragmentIDs.remove(fragment.id)
                placeholderPaintedFragmentIDs.remove(fragment.id)
            } else if case .text = fragment.content {
                if let image = synchronousContent[fragment.id] {
                    tileChunkSublayers.removeValue(forKey: identity)?.forEach { $0.removeFromSuperlayer() }
                    tiledContentByFragmentID.removeValue(forKey: fragment.id)
                    sub.contents = image
                    appliedRasterIdentityByFragmentID[fragment.id] = ObjectIdentifier(image)
                } else if let tiles = tiledContent[fragment.id] {
                    // A tall paragraph's tiles, stacked inside this fragment's own layer;
                    // unchanged tiles keep their layer untouched.
                    sub.contents = nil
                    appliedRasterIdentityByFragmentID.removeValue(forKey: fragment.id)
                    tiledContentByFragmentID[fragment.id] = tiles
                    reconcileChunkLayers(identity: identity, chunks: tiles.chunks, into: sub, origin: .zero)
                } else if contentUpdatePolicy == .authoritative {
                    tileChunkSublayers.removeValue(forKey: identity)?.forEach { $0.removeFromSuperlayer() }
                    tiledContentByFragmentID.removeValue(forKey: fragment.id)
                    sub.contents = nil
                    appliedRasterIdentityByFragmentID.removeValue(forKey: fragment.id)
                }
                // Resize layers use the actual bitmap canvas, including ink overhang.
                sub.backgroundColor = nil
                mediaFragmentIDs.remove(fragment.id)
                placeholderPaintedFragmentIDs.remove(fragment.id)
            } else {
                tileChunkSublayers.removeValue(forKey: identity)?.forEach { $0.removeFromSuperlayer() }
                tiledContentByFragmentID.removeValue(forKey: fragment.id)
                appliedRasterIdentityByFragmentID.removeValue(forKey: fragment.id)
                sub.backgroundColor = nil
                sub.contents = nil  // image→geometry reclassification must not leave stale image visible
                mediaFragmentIDs.remove(fragment.id)
                placeholderPaintedFragmentIDs.remove(fragment.id)
                if case .video(let video) = fragment.content {
                    applyVideoHost(for: fragment, descriptor: video, container: sub, poster: synchronousContent[fragment.id])
                } else if case .gif(let gif) = fragment.content {
                    applyGIFHost(for: fragment, descriptor: gif, container: sub, firstFrame: synchronousContent[fragment.id])
                } else if case .live(let live) = fragment.content {
                    applyLiveHost(for: fragment, descriptor: live, container: sub)
                }
            }

            sub.frame = fragment.frame
            // Placeholders (BlurHash, thumbnail) are meant to stretch over the slot; only the real
            // image may be a whole preview that needs its centre picked out.
            if case .image = fragment.content, !placeholderPaintedFragmentIDs.contains(fragment.id) {
                syncImageCrop(sub)
            } else {
                resetImageCrop(sub)
            }

            #if DEBUG
            assertLayerInvariants(sub)
            #endif
        }

        enforceFragmentZOrder(fragments)

        // If a re-layout added new image fragments without content, reopen the wait gate.
        // New unloaded fragments get per-sublayer gray tint (above); we intentionally do NOT
        // re-show the full placeholder gradient — hiding already-loaded content would be worse
        // UX than the per-sublayer tint for the new arrival.
        if allMediaLoaded && mediaFragmentIDs.contains(where: { layer(for: $0)?.contents == nil }) {
            allMediaLoaded = false
        }

        // Reveal any already-paintable text immediately. The full-cell gradient must not cover
        // it while an unrelated image is still loading; that image keeps its own gray tint.
        let hasPaintedText = fragments.contains { fragment in
            switch fragment.content {
            case .text: synchronousContent[fragment.id] != nil || tiledContent[fragment.id] != nil
            case .icon: true
            default: false
            }
        }
        let allMediaReady = !mediaFragmentIDs.isEmpty
            && mediaFragmentIDs.allSatisfy({ layer(for: $0)?.contents != nil })

        // A fully synchronous image mount also reveals immediately, without a fade.
        // Must run inside setDisableActions(true) so the opacity changes are instant.
        // A video or GIF host paints its own background and poster, so the cell reveals at once.
        if hasPaintedText || allMediaReady || !videoHosts.isEmpty || !gifHosts.isEmpty || !liveHosts.isEmpty {
            if allMediaReady {
                allMediaLoaded = true
            }
            placeholderLayer.opacity = 0
            contentLayer.opacity = 1
        }

        CATransaction.commit()
    }

    /// Hides the full-cell gray gradient for an empty mount of a media-free item, so a brand-new
    /// text message (e.g. a chat reply) doesn't flash gray for the one async gap before
    /// its first text raster lands. Only affects that empty window: the later real-content delivery
    /// drives placeholder/content opacity itself (see `applyLayout`), and a cross-item recycle
    /// re-raises the placeholder in `prepareForReuse`. Media items skip this — the gray box is their
    /// intended loading affordance.
    var isPlaceholderVisible: Bool { placeholderLayer.opacity > 0 }

    func suppressPlaceholderForEmptyMount() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeholderLayer.opacity = 0
        CATransaction.commit()
    }

    /// Reconciles only the ordered blocks intersecting `viewportInCell`.
    /// Returns blocks that became active and may need an async image request.
    @discardableResult
    func updateBlockViewport(
        fragments: [Fragment],
        viewportInCell: CGRect,
        synchronousContent: [Int: CGImage]
    ) -> [Fragment] {
        updateBlockViewport(
            fragments: fragments, viewportInCell: viewportInCell,
            synchronousContent: synchronousContent, tiledContent: [:]
        )
    }

    /// A committed snapshot replaces geometry; ordinary viewport updates reuse the same storage.
    func updateCommittedBlockViewport(
        fragments: [Fragment],
        viewportInCell: CGRect,
        synchronousContent: [Int: CGImage],
        tiledContent: [Int: TiledLayerContent]
    ) -> [Fragment] {
        if sameFragmentSnapshot(fragments, blockFragments) {
            return updateBlockViewport(
                viewportInCell: viewportInCell,
                synchronousContent: synchronousContent,
                tiledContent: tiledContent,
                contentUpdatePolicy: .incremental
            )
        }
        return updateBlockViewport(
            fragments: fragments, viewportInCell: viewportInCell,
            synchronousContent: synchronousContent, tiledContent: tiledContent
        )
    }

    func updateBlockViewport(
        fragments: [Fragment],
        viewportInCell: CGRect,
        synchronousContent: [Int: CGImage],
        tiledContent: [Int: TiledLayerContent]
    ) -> [Fragment] {
        blockFragments = fragments
        blockFrames = []
        blockFragmentRanges = []
        blockFrames.reserveCapacity(fragments.count)
        blockFragmentRanges.reserveCapacity(fragments.count)
        var index = 0
        while index < fragments.count {
            blockFrames.append(fragments[index].frame)
            blockFragmentRanges.append(index..<(index + 1))
            index += 1
        }
        activeBlockFragmentIDs.removeAll(keepingCapacity: true)
        return updateBlockViewport(
            viewportInCell: viewportInCell,
            synchronousContent: synchronousContent,
            tiledContent: tiledContent,
            contentUpdatePolicy: .authoritative
        )
    }

    /// Updates residency from already-recorded layout metadata. This is the scroll-path entry
    /// point: binary search plus the newly active blocks, with no full-fragment scan.
    @discardableResult
    func updateBlockViewport(
        viewportInCell: CGRect,
        synchronousContent: [Int: CGImage]
    ) -> [Fragment] {
        updateBlockViewport(
            viewportInCell: viewportInCell, synchronousContent: synchronousContent, tiledContent: [:]
        )
    }

    func updateBlockViewport(
        viewportInCell: CGRect,
        synchronousContent: [Int: CGImage],
        tiledContent: [Int: TiledLayerContent]
    ) -> [Fragment] {
        updateBlockViewport(
            viewportInCell: viewportInCell,
            synchronousContent: synchronousContent,
            tiledContent: tiledContent,
            contentUpdatePolicy: .incremental
        )
    }

    private func updateBlockViewport(
        viewportInCell: CGRect,
        synchronousContent: [Int: CGImage],
        tiledContent: [Int: TiledLayerContent],
        contentUpdatePolicy: ContentUpdatePolicy
    ) -> [Fragment] {
        guard !blockFragments.isEmpty else { return [] }

        let groupRange = BlockViewportRange.activeRange(in: blockFrames, window: viewportInCell)
        let range = groupRange.isEmpty
            ? 0..<0
            : blockFragmentRanges[groupRange.lowerBound].lowerBound..<blockFragmentRanges[groupRange.upperBound - 1].upperBound
        let active = Array(blockFragments[range])
        let nextIDs = Set(active.map(\.id))
        let idsChanged = nextIDs != activeBlockFragmentIDs
        let hasNewContent = hasUnappliedContent(
            activeIDs: nextIDs,
            synchronousContent: synchronousContent,
            tiledContent: tiledContent
        )
        guard idsChanged || hasNewContent else { return [] }

        let enteringIDs: Set<Int>
        if idsChanged {
            enteringIDs = nextIDs.subtracting(activeBlockFragmentIDs)
            let leavingIDs = activeBlockFragmentIDs.subtracting(nextIDs)
            cancelPendingMedia(for: leavingIDs)
            activeBlockFragmentIDs = nextIDs

            // The active set can change without changing its count, so force the exact id diff.
            needsSublayerReconcile = true
        } else {
            enteringIDs = []
        }
        applyLayout(
            active,
            synchronousContent: synchronousContent,
            tiledContent: tiledContent,
            contentUpdatePolicy: contentUpdatePolicy
        )
        return active.filter { enteringIDs.contains($0.id) }
    }

    private func hasUnappliedContent(
        activeIDs: Set<Int>,
        synchronousContent: [Int: CGImage],
        tiledContent: [Int: TiledLayerContent]
    ) -> Bool {
        for (id, image) in synchronousContent where activeIDs.contains(id) {
            if appliedRasterIdentityByFragmentID[id] != ObjectIdentifier(image) {
                return true
            }
        }
        for (id, content) in tiledContent where activeIDs.contains(id) {
            guard let applied = tiledContentByFragmentID[id], tiledContentMatches(applied, content) else {
                return true
            }
        }
        return false
    }

    private func tiledContentMatches(_ lhs: TiledLayerContent, _ rhs: TiledLayerContent) -> Bool {
        guard lhs.chunks.count == rhs.chunks.count, lhs.size == rhs.size else { return false }
        for index in lhs.chunks.indices {
            let left = lhs.chunks[index]
            let right = rhs.chunks[index]
            if left.size != right.size || !sameImage(left.image, right.image) {
                return false
            }
        }
        return true
    }

    private func sameImage(_ lhs: CGImage?, _ rhs: CGImage?) -> Bool {
        switch (lhs, rhs) {
        case let (left?, right?):
            return left === right
        case (nil, nil):
            return true
        default:
            return false
        }
    }

    // MARK: - Content

    /// Which placeholder a real-image `applyContent` delivery replaced — lets callers
    /// distinguish a gray→image transition from a thumbnail/BlurHash→image one.
    typealias ContentTransitionKind = CellContentTransition

    /// Apply a pre-decoded BGRA8888-normalised image. Crossfades over 0.2s via CATransition
    /// (`CALayer.contents` has no default CA action, so an instant swap would otherwise occur),
    /// then fades out the placeholder once all image fragments have arrived.
    ///
    /// `itemID` must match `currentItemID` — this rejects stale callbacks racing a cross-item
    /// recycle so another item's image can never paint on this cell. Returns nil if rejected or
    /// the fragment id has no sublayer.
    @discardableResult
    public func applyContent(id: Int, image: CGImage, for itemID: AnyHashable) -> ContentTransitionKind? {
        // Privacy guard: reject stale callbacks from a previous item's fetch.
        // nil currentItemID means the cell is fresh/unbound — any delivery is accepted.
        if let currentID = currentItemID, currentID != itemID {
            RenderCell._privacyGuardFiredCount += 1
            return nil
        }
        guard let sub = layer(for: id) else { return nil }
        // Already on screen (a sync paint from cache beat this fetch's hop to main): no second fade,
        // and no delivery to report.
        if let current = sub.contents, (current as AnyObject) === image { return nil }

        let transitionKind: ContentTransitionKind = placeholderPaintedFragmentIDs.remove(id) != nil
            ? .fromThumbnailPlaceholder
            : .fromGrayPlaceholder

        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.2
        sub.add(fade, forKey: "contents-fade")
        sub.contents = image  // explicit animation is unaffected by setDisableActions
        appliedRasterIdentityByFragmentID[id] = ObjectIdentifier(image)
        if mediaFragmentIDs.contains(id) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            syncImageCrop(sub)
            CATransaction.commit()
        }

        // Clear placeholder tint without animating it
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sub.backgroundColor = nil
        CATransaction.commit()

        fadeOutPlaceholderIfAllReady()

        RenderCell._debugApplyContentCount += 1

        return transitionKind
    }

    // MARK: - Media Handles

    /// Register a Task token for a pending image fetch. The Task's body must capture this cell
    /// weakly to avoid a retain cycle that outlives cancellation.
    func addMediaHandle(_ handle: MediaHandle) {
        mediaHandles.append(handle)
    }

    /// Claims the image fetch `key` for `fragmentID`. False when the same fetch is still running or
    /// its image is already on screen: a re-entered viewport pass must not fetch and fade it twice.
    /// A cleared layer (repair) or a new url/size starts a fresh fetch.
    func beginImageFetch(_ key: AnyHashable, for fragmentID: Int) -> Bool {
        if imageFetchKeys[fragmentID] == key {
            if imageFetchesInFlight.contains(fragmentID) { return false }
            if appliedRasterIdentityByFragmentID[fragmentID] != nil, layer(for: fragmentID)?.contents != nil { return false }
        }
        imageFetchKeys[fragmentID] = key
        imageFetchesInFlight.insert(fragmentID)
        return true
    }

    /// Marks the fetch `key` for `fragmentID` as returned (delivered, failed or cancelled).
    func endImageFetch(_ key: AnyHashable, for fragmentID: Int) {
        guard imageFetchKeys[fragmentID] == key else { return }
        imageFetchesInFlight.remove(fragmentID)
    }

    /// Registers a fetch owned by one resident block so leaving that block cancels it eagerly.
    func addMediaHandle(_ handle: MediaHandle, for fragmentID: Int) {
        mediaHandlesByFragmentID[fragmentID, default: []].append(handle)
    }

    /// Cancel all pending media fetch Tasks without clearing sublayer contents — call at recycle
    /// time to release decode slots immediately; `prepareForReuse` clears content later.
    func cancelPendingMedia() {
        mediaHandles.forEach { $0.cancel() }
        mediaHandles.removeAll(keepingCapacity: true)
        for handles in mediaHandlesByFragmentID.values { handles.forEach { $0.cancel() } }
        mediaHandlesByFragmentID.removeAll(keepingCapacity: true)
        imageFetchKeys.removeAll(keepingCapacity: true)
        imageFetchesInFlight.removeAll(keepingCapacity: true)
    }

    private func cancelPendingMedia(for fragmentIDs: Set<Int>) {
        for id in fragmentIDs {
            mediaHandlesByFragmentID.removeValue(forKey: id)?.forEach { $0.cancel() }
            imageFetchKeys.removeValue(forKey: id)
            imageFetchesInFlight.remove(id)
        }
    }

    // MARK: - Private

    /// Renders a fragment's first-paint placeholder via `placeholderRenderer`, trying thumbnail,
    /// then BlurHash, then a custom payload, in that order. Runs synchronously on MainActor —
    /// only call when `sub.contents == nil`.
    private func decodePlaceholder(_ descriptor: ImageDescriptor, targetSize: CGSize) -> CGImage? {
        if let data = descriptor.thumbnailData,
           let image = placeholderRenderer.render(
               .thumbnail(data), targetSize: targetSize, cornerRadius: descriptor.cornerRadius
           ) {
            return image
        }
        if let hash = descriptor.blurHash,
           let image = placeholderRenderer.render(
               .blurHash(hash), targetSize: targetSize, cornerRadius: descriptor.cornerRadius
           ) {
            return image
        }
        if let payload = descriptor.customPlaceholderPayload,
           let image = placeholderRenderer.render(
               .custom(payload), targetSize: targetSize, cornerRadius: descriptor.cornerRadius
           ) {
            return image
        }
        return nil
    }

    private func fadeOutPlaceholderIfAllReady() {
        guard !allMediaLoaded else { return }  // already revealed — skip O(N) check
        guard !mediaFragmentIDs.isEmpty else { return }
        guard mediaFragmentIDs.allSatisfy({ layer(for: $0)?.contents != nil }) else { return }

        allMediaLoaded = true

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        placeholderLayer.opacity = 0
        contentLayer.opacity = 1
        CATransaction.commit()
    }

    #if DEBUG
    private func assertLayerInvariants(_ l: CALayer) {
        assert(!l.masksToBounds, "masksToBounds forbidden — round at decode time via CGContext")
        assert(l.cornerRadius == 0, "cornerRadius forbidden — round at decode time via CGContext")
        assert(!(l is CATextLayer), "CATextLayer forbidden — use NSTextLayoutManager → CGImage → plain CALayer")
    }

    #endif

    func layerIdentity(for fragment: Fragment) -> LayerIdentity {
        fragment.blockID.map { .block($0) } ?? .positional(fragment.id)
    }

    private func layer(for fragmentID: Int) -> CALayer? {
        guard let identity = layerIdentityByFragmentID[fragmentID] else { return nil }
        return sublayers[identity]
    }
}
#endif
