// VelocityUIVideoFeedRuntimeViewController.swift

import SwiftUI
import UIKit
import VelocityUI

/// Live-only demo for video (VelocityUI-ns55.6): an Instagram-style 3-column grid of square
/// photos with 3-4 square videos and 2 GIFs per 15 tiles, at seeded-random spots. Clips carry no
/// `posterURL`: the poster is the generated first frame, so the poster-to-video switch is seamless.
/// GIFs come from `GIFFixtureFactory` (generated on device, cached), so they need no network.
@MainActor
final class VelocityUIVideoFeedRuntimeViewController: UIViewController {
    private let items: [BenchmarkItem]
    private let harness: BenchmarkHarness
    private let environment = RenderEnvironment()
    private var liveMetrics: LiveMetricsController?
    private let model = VideoFeedModel()
    private var shuffleRound = 0

    init(items: [BenchmarkItem], harness: BenchmarkHarness) {
        self.items = items
        self.harness = harness
        super.init(nibName: nil, bundle: nil)
        title = "VelocityUI — Video feed"
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(title: "Shuffle", style: .plain, target: self, action: #selector(shuffleTiles)),
            UIBarButtonItem(title: "Nearby", style: .plain, target: self, action: #selector(shuffleNearby)),
        ]
    }

    /// Replaces the feed's items with a reordered copy, so AsyncFeed diffs a real data update.
    @objc private func shuffleTiles() {
        guard !model.tiles.isEmpty else { return }
        shuffleRound += 1
        model.tiles = VideoFeedRow.shuffled(model.tiles, round: shuffleRound)
    }

    /// Same reorder as the Texture screen's Nearby button: tiles swap with nearby tiles only.
    @objc private func shuffleNearby() {
        guard !model.tiles.isEmpty else { return }
        shuffleRound += 1
        model.tiles = VideoFeedRow.shuffledNearby(model.tiles, round: shuffleRound)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let items = self.items
        Task { [weak self] in
            // Cached after the first launch; a failure only drops the GIF tiles.
            let gifs = await Task.detached(priority: .userInitiated) { (try? GIFFixtureFactory.urls()) ?? [] }.value
            self?.mountFeed(tiles: VideoFeedRow.mix(items, gifs: gifs))
        }
    }

    private func mountFeed(tiles: [VideoFeedRow]) {
        model.tiles = tiles
        let hostVC = UIHostingController(rootView: VideoFeedView(model: model, environment: environment))
        addChild(hostVC)
        hostVC.view.frame = view.bounds
        hostVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hostVC.view)
        hostVC.didMove(toParent: self)
        // The feed's scroll view exists after the hosting controller's first layout pass.
        DispatchQueue.main.async { [weak self] in self?.startMetrics() }
    }

    private func startMetrics() {
        guard liveMetrics == nil, viewIfLoaded?.window != nil, let scrollView = view.firstScrollView else { return }
        let c = LiveMetricsController(
            scrollView: scrollView, harness: harness, imageMode: LaunchArguments().imageMode,
            runtimeLabel: "VelocityUI-video")
        c.start()
        liveMetrics = c
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        startMetrics() // No-op until the feed is mounted; covers a mount that beat the window.
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        liveMetrics?.stop()
        liveMetrics = nil
    }
}

// MARK: - Data

struct VideoClip: Sendable, Equatable {
    let url: URL
    /// Must show this clip (it stands in until the first frame renders); nil generates one.
    let posterURL: URL?
}

/// One grid tile: a photo, a video or a GIF.
enum VideoFeedRow: Identifiable, Sendable, Equatable {
    case image(BenchmarkItem)
    case video(id: Int, clip: VideoClip)
    case gif(id: Int, url: URL)

    var id: Int {
        switch self {
        case .image(let item): return item.id
        case .video(let id, _): return 1_000_000 + id
        case .gif(let id, _): return 2_000_000 + id
        }
    }

    private static let videoURLs: [URL] = [
        "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4",
        "https://test-videos.co.uk/vids/jellyfish/mp4/h264/360/Jellyfish_360_10s_1MB.mp4",
        "https://test-videos.co.uk/vids/sintel/mp4/h264/360/Sintel_360_10s_1MB.mp4",
        "https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4",
        "https://interactive-examples.mdn.mozilla.net/media/cc0-videos/friday.mp4",
    ].compactMap(URL.init(string:))

    static let columns = 3
    static let spacing: CGFloat = 2
    /// Tiles per block; each block holds 3 or 4 videos, and 2 GIFs when `gifs` is not empty.
    static let blockSize = 15
    static let gifsPerBlock = 2

    /// Photos in order, with 3-4 videos (and `gifsPerBlock` GIFs) dropped into every block of 15
    /// tiles at seeded-random spots: the same layout on every launch. No clip gets a `posterURL`.
    /// With no `gifs` the layout is exactly the video-only one.
    static func mix(_ items: [BenchmarkItem], gifs: [URL] = [], seed: UInt64 = 0x5EED) -> [VideoFeedRow] {
        var rng = SplitMix64(seed: seed)
        var result: [VideoFeedRow] = []
        var photos = items[...]
        var clipNumber = 0
        var gifNumber = 0
        while !photos.isEmpty {
            let videoCount = 3 + Int(rng.next() % 2)
            var spots = Set<Int>()
            while spots.count < videoCount { spots.insert(Int(rng.next() % UInt64(blockSize))) }
            var gifSpots = Set<Int>()
            while !gifs.isEmpty && gifSpots.count < gifsPerBlock {
                let spot = Int(rng.next() % UInt64(blockSize))
                if !spots.contains(spot) { gifSpots.insert(spot) }
            }
            for slot in 0..<blockSize {
                if spots.contains(slot) {
                    let url = videoURLs[clipNumber % videoURLs.count]
                    result.append(.video(id: clipNumber, clip: VideoClip(url: url, posterURL: nil)))
                    clipNumber += 1
                } else if gifSpots.contains(slot) {
                    result.append(.gif(id: gifNumber, url: gifs[gifNumber % gifs.count]))
                    gifNumber += 1
                } else if let photo = photos.popFirst() {
                    result.append(.image(photo))
                } else {
                    break
                }
            }
        }
        return result
    }
}

extension VideoFeedRow {
    /// Seeded shuffle: the N-th Shuffle tap gives the same order on the VelocityUI and Texture screens.
    static func shuffled(_ tiles: [VideoFeedRow], round: Int) -> [VideoFeedRow] {
        var rng = SplitMix64(seed: 0x5_4FF1E &+ UInt64(round))
        return tiles.shuffled(using: &rng)
    }

    /// Seeded shuffle inside each run of `groupSize` tiles (4 rows), so tiles trade places with
    /// on-screen neighbours and a move animation has somewhere visible to go.
    static func shuffledNearby(_ tiles: [VideoFeedRow], round: Int, groupSize: Int = 12) -> [VideoFeedRow] {
        var rng = SplitMix64(seed: 0x4EA2B &+ UInt64(round))
        return stride(from: 0, to: tiles.count, by: groupSize).flatMap { start in
            tiles[start..<min(start + groupSize, tiles.count)].shuffled(using: &rng)
        }
    }
}

/// Small deterministic generator, so the demo grid is stable between launches and in tests.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - SwiftUI feed view

/// Holds the feed's items so the Shuffle button can replace them.
@MainActor @Observable
private final class VideoFeedModel {
    var tiles: [VideoFeedRow] = []
}

private struct VideoFeedView: View {
    let model: VideoFeedModel
    let environment: RenderEnvironment

    var body: some View {
        AsyncFeed(
            items: model.tiles, environment: environment,
            layout: .grid(columns: VideoFeedRow.columns, spacing: VideoFeedRow.spacing)
        ) { tile in
            VideoGridTile(tile: tile)
        }
    }
}

// MARK: - Cell DSL

private struct VideoGridTile: RenderView {
    let tile: VideoFeedRow

    var renderBody: VStackNode {
        VStackNode(alignment: .leading, spacing: 0) {
            if case .image(let item) = tile {
                AsyncImageNode(url: item.imageURL, aspectRatio: 1, contentMode: .fill)
                    .placeholder(thumbnail: item.thumbnailData)
                    .placeholder(blurHash: item.blurHash)
            }
            if case .video(_, let clip) = tile {
                AsyncVideoNode(url: clip.url, posterURL: clip.posterURL, aspectRatio: 1, contentMode: .fill)
                    .autoplay(.onVisible(threshold: 0.6))
                    .loop(true)
                    .muted(true)
            }
            if case .gif(_, let url) = tile {
                AsyncGIFNode(url: url, aspectRatio: 1, contentMode: .fill)
            }
        }
    }
}
