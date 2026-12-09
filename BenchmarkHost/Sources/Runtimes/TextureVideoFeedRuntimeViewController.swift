// TextureVideoFeedRuntimeViewController.swift

@preconcurrency import AsyncDisplayKit
import AVFoundation
import UIKit

/// Texture twin of `VelocityUIVideoFeedRuntimeViewController`: the same `VideoFeedRow.mix` tiles
/// (photos, videos, GIFs) in a 3-column grid of squares with 2pt spacing, live-only, with the HUD.
///
/// Asymmetries vs the VelocityUI screen, all idiomatic Texture behaviour:
/// - Photos: `ASNetworkImageNode.url` on the vendored Texture, which has no PINRemoteImage, so it
///   downloads through `ASBasicImageDownloader` with no image cache. Placeholder is a flat hue
///   colour (VelocityUI shows the thumbnail/blurhash).
/// - Videos: `ASVideoNode` autoplays every visible clip; there is no cap on live players
///   (VelocityUI keeps at most `maxAttached` players and starts at 60% visibility).
/// - GIFs: `TextureGIFImage` pre-decodes all frames per tile; `ASImageNode` drives playback with
///   its own display link per tile (VelocityUI shares one clock and a frame ring buffer).
@MainActor
final class TextureVideoFeedRuntimeViewController: ASDKViewController<ASCollectionNode> {
    private let items: [BenchmarkItem]
    private let harness: BenchmarkHarness
    private var tiles: [VideoFeedRow] = []
    private var liveMetrics: LiveMetricsController?
    private var shuffleRound = 0

    init(items: [BenchmarkItem], harness: BenchmarkHarness) {
        self.items = items
        self.harness = harness
        let layout = UICollectionViewFlowLayout()
        layout.minimumLineSpacing = VideoFeedRow.spacing
        layout.minimumInteritemSpacing = VideoFeedRow.spacing
        layout.sectionInset = .zero
        super.init(node: ASCollectionNode(collectionViewLayout: layout))
        title = "Texture — Video feed"
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(title: "Shuffle", style: .plain, target: self, action: #selector(shuffleTiles)),
            UIBarButtonItem(title: "Nearby", style: .plain, target: self, action: #selector(shuffleNearby)),
        ]
        node.dataSource = self
        node.delegate = self
        // Same lead as the Texture list runtime.
        let tuning = ASRangeTuningParameters(leadingBufferScreenfuls: 2, trailingBufferScreenfuls: 1)
        node.setTuningParameters(tuning, for: .full, rangeType: .preload)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        node.view.backgroundColor = .systemBackground
        let items = self.items
        Task { @MainActor [weak self] in
            let gifs = await Task.detached(priority: .userInitiated) { (try? GIFFixtureFactory.urls()) ?? [] }.value
            guard let self else { return }
            self.tiles = VideoFeedRow.mix(items, gifs: gifs)
            self.node.reloadData(completion: nil)
        }
    }

    /// Same seeded order as the VelocityUI screen.
    @objc private func shuffleTiles() {
        guard !tiles.isEmpty else { return }
        shuffleRound += 1
        moveTiles(to: VideoFeedRow.shuffled(tiles, round: shuffleRound))
    }

    /// Tiles swap with nearby tiles only, so the move animation stays on screen.
    @objc private func shuffleNearby() {
        guard !tiles.isEmpty else { return }
        shuffleRound += 1
        moveTiles(to: VideoFeedRow.shuffledNearby(tiles, round: shuffleRound))
    }

    /// A batch of moves (not reloadData) keeps the cell nodes alive and lets Texture animate
    /// every tile to its new slot. `newTiles` must be a permutation of `tiles`.
    private func moveTiles(to newTiles: [VideoFeedRow]) {
        let oldIndex = Dictionary(tiles.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        tiles = newTiles
        let moves = newTiles.enumerated().compactMap { newIdx, tile -> (Int, Int)? in
            guard let old = oldIndex[tile.id], old != newIdx else { return nil }
            return (old, newIdx)
        }
        node.performBatch(animated: true, updates: {
            for (old, new) in moves {
                node.moveItem(at: IndexPath(item: old, section: 0), to: IndexPath(item: new, section: 0))
            }
        }, completion: nil)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard liveMetrics == nil else { return }
        let c = LiveMetricsController(
            scrollView: node.view, harness: harness, imageMode: LaunchArguments().imageMode,
            runtimeLabel: "Texture-video")
        c.start()
        liveMetrics = c
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        liveMetrics?.stop()
        liveMetrics = nil
    }

    fileprivate var tileSide: CGFloat {
        let width = node.view.bounds.width > 0 ? node.view.bounds.width : UIScreen.main.bounds.width
        let columns = CGFloat(VideoFeedRow.columns)
        return floor((width - VideoFeedRow.spacing * (columns - 1)) / columns)
    }
}

extension TextureVideoFeedRuntimeViewController: @preconcurrency ASCollectionDataSource {
    func numberOfSections(in collectionNode: ASCollectionNode) -> Int { 1 }

    func collectionNode(_ collectionNode: ASCollectionNode, numberOfItemsInSection section: Int) -> Int {
        tiles.count
    }

    func collectionNode(_ collectionNode: ASCollectionNode, nodeBlockForItemAt indexPath: IndexPath) -> ASCellNodeBlock {
        let tile = tiles[indexPath.item]
        return { TextureVideoFeedTileNode(tile: tile) }
    }
}

extension TextureVideoFeedRuntimeViewController: @preconcurrency ASCollectionDelegateFlowLayout {
    func collectionNode(_ collectionNode: ASCollectionNode, constrainedSizeForItemAt indexPath: IndexPath) -> ASSizeRange {
        let side = tileSide
        return ASSizeRangeMake(CGSize(width: side, height: side))
    }
}

// MARK: - Tile

// @unchecked Sendable: mutable state (gifTask) is touched only from Texture's main-thread
// interface-state callbacks.
private final class TextureVideoFeedTileNode: ASCellNode, @unchecked Sendable {
    private let tile: VideoFeedRow
    private let content: ASDisplayNode
    private var gifTask: Task<Void, Never>?

    init(tile: VideoFeedRow) {
        self.tile = tile
        switch tile {
        case .image(let item):
            let image = ASNetworkImageNode()
            image.contentMode = .scaleAspectFill
            image.backgroundColor = UIColor(hue: item.placeholderHue, saturation: 0.5, brightness: 0.8, alpha: 1)
            content = image
        case .video:
            // The asset is set in didEnterPreloadState: ASVideoNode.setAsset asserts main thread,
            // and Texture builds cell nodes on a background queue.
            let video = ASVideoNode()
            video.gravity = AVLayerVideoGravity.resizeAspectFill.rawValue
            video.shouldAutoplay = true
            video.shouldAutorepeat = true
            video.muted = true
            video.backgroundColor = .black
            content = video
        case .gif:
            let image = ASImageNode()
            image.contentMode = .scaleAspectFill
            image.backgroundColor = .secondarySystemBackground
            content = image
        }
        super.init()
        automaticallyManagesSubnodes = true
    }

    override func didEnterPreloadState() {
        super.didEnterPreloadState()
        MainActor.assumeIsolated {
            switch tile {
            case .image(let item):
                (content as? ASNetworkImageNode)?.url = item.imageURL
            case .gif(_, let url):
                guard gifTask == nil, (content as? ASImageNode)?.animatedImage == nil else { return }
                gifTask = Task { @MainActor [weak self] in
                    let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
                    guard let self, let data, !Task.isCancelled else { return }
                    (self.content as? ASImageNode)?.animatedImage = TextureGIFImage(data: data)
                    self.gifTask = nil
                }
            case .video(_, let clip):
                guard let video = content as? ASVideoNode, video.asset == nil else { return }
                video.asset = AVURLAsset(url: clip.url) // Re-triggers ASVideoNode's own preload.
            }
        }
    }

    override func didExitPreloadState() {
        super.didExitPreloadState()
        MainActor.assumeIsolated {
            switch tile {
            case .image:
                (content as? ASNetworkImageNode)?.url = nil
            case .gif:
                gifTask?.cancel()
                gifTask = nil
                (content as? ASImageNode)?.animatedImage = nil
            case .video:
                break
            }
        }
    }

    override func layoutSpecThatFits(_ constrainedSize: ASSizeRange) -> ASLayoutSpec {
        ASRatioLayoutSpec(ratio: 1, child: content)
    }
}
