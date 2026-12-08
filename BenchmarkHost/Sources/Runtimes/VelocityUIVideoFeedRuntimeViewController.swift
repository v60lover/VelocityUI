// VelocityUIVideoFeedRuntimeViewController.swift

import SwiftUI
import UIKit
import VelocityUI

/// Live-only demo for video (VelocityUI-ns55.6): an Instagram-style 3-column grid of square
/// photos with 3-4 square videos per 15 tiles, at seeded-random spots. Clips carry no
/// `posterURL`: the poster is the generated first frame, so the poster-to-video switch is seamless.
@MainActor
final class VelocityUIVideoFeedRuntimeViewController: UIViewController {
    private let tiles: [VideoFeedRow]
    private let environment = RenderEnvironment()

    init(items: [BenchmarkItem]) {
        self.tiles = VideoFeedRow.mix(items)
        super.init(nibName: nil, bundle: nil)
        title = "VelocityUI — Video feed"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let hostVC = UIHostingController(rootView: VideoFeedView(tiles: tiles, environment: environment))
        addChild(hostVC)
        hostVC.view.frame = view.bounds
        hostVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hostVC.view)
        hostVC.didMove(toParent: self)
    }
}

// MARK: - Data

struct VideoClip: Sendable, Equatable {
    let url: URL
    /// Must show this clip (it stands in until the first frame renders); nil generates one.
    let posterURL: URL?
}

/// One grid tile: a photo or a video.
enum VideoFeedRow: Identifiable, Sendable, Equatable {
    case image(BenchmarkItem)
    case video(id: Int, clip: VideoClip)

    var id: Int {
        switch self {
        case .image(let item): return item.id
        case .video(let id, _): return 1_000_000 + id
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
    /// Tiles per block; each block holds 3 or 4 videos.
    static let blockSize = 15

    /// Photos in order, with 3-4 videos dropped into every block of 15 tiles at seeded-random
    /// spots: the same layout on every launch. No clip gets a `posterURL`.
    static func mix(_ items: [BenchmarkItem], seed: UInt64 = 0x5EED) -> [VideoFeedRow] {
        var rng = SplitMix64(seed: seed)
        var result: [VideoFeedRow] = []
        var photos = items[...]
        var clipNumber = 0
        while !photos.isEmpty {
            let videoCount = 3 + Int(rng.next() % 2)
            var spots = Set<Int>()
            while spots.count < videoCount { spots.insert(Int(rng.next() % UInt64(blockSize))) }
            for slot in 0..<blockSize {
                if spots.contains(slot) {
                    let url = videoURLs[clipNumber % videoURLs.count]
                    result.append(.video(id: clipNumber, clip: VideoClip(url: url, posterURL: nil)))
                    clipNumber += 1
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

private struct VideoFeedView: View {
    let tiles: [VideoFeedRow]
    let environment: RenderEnvironment

    var body: some View {
        AsyncFeed(
            items: tiles, environment: environment,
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
        }
    }
}
