// VelocityUITallVideoGridRuntimeViewController.swift

import SwiftUI
import UIKit
import VelocityUI

/// Live-only demo for row spans: a 3-column grid of square photos with tall 1x3 videos that
/// alternate between the left and the right column. Rows have a fixed height (one column width),
/// which `.gridSpan` needs to let a tile cover several rows.
@MainActor
final class VelocityUITallVideoGridRuntimeViewController: UIViewController {
    private let items: [BenchmarkItem]
    private let harness: BenchmarkHarness
    private let environment = RenderEnvironment()
    private var liveMetrics: LiveMetricsController?

    init(items: [BenchmarkItem], harness: BenchmarkHarness) {
        self.items = items
        self.harness = harness
        super.init(nibName: nil, bundle: nil)
        title = "Grid — tall videos"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let spacing = VideoFeedRow.spacing
        let columns = CGFloat(VideoFeedRow.columns)
        let rowHeight = ((view.bounds.width - spacing * (columns - 1)) / columns).rounded(.down)
        let feedView = TallVideoGridView(
            tiles: VideoFeedRow.tallVideoMix(items), environment: environment, rowHeight: rowHeight)
        let hostVC = UIHostingController(rootView: feedView)
        addChild(hostVC)
        hostVC.view.frame = view.bounds
        hostVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hostVC.view)
        hostVC.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard liveMetrics == nil, let scrollView = view.firstScrollView else { return }
        let c = LiveMetricsController(
            scrollView: scrollView, harness: harness, imageMode: LaunchArguments().imageMode,
            runtimeLabel: "VelocityUI-grid-tall-video")
        c.start()
        liveMetrics = c
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        liveMetrics?.stop()
        liveMetrics = nil
    }
}

// MARK: - Data

extension VideoFeedRow {
    /// Rows a tall video covers.
    static let tallVideoRows = 3

    /// Photos with one tall video every 5 rows, alternating left and right. The span grid fills
    /// free cells left to right, so a video first in its row lands in the left column and a video
    /// third in its row lands in the right one; the 6 photos after it fill the other two columns.
    static func tallVideoMix(_ items: [BenchmarkItem]) -> [VideoFeedRow] {
        var result: [VideoFeedRow] = []
        var photos = items[...]
        var clipNumber = 0
        var onLeft = true
        while !photos.isEmpty {
            // Video block: 3 rows = 1 video + 6 photos; then 2 plain rows of 3 photos.
            let videoSlot = onLeft ? 0 : 2
            for slot in 0..<13 {
                if slot == videoSlot {
                    let url = videoURLs[clipNumber % videoURLs.count]
                    result.append(.video(id: clipNumber, clip: VideoClip(url: url, posterURL: nil)))
                    clipNumber += 1
                } else if let photo = photos.popFirst() {
                    result.append(.image(photo))
                }
            }
            onLeft.toggle()
        }
        return result
    }
}

// MARK: - SwiftUI feed view

private struct TallVideoGridView: View {
    let tiles: [VideoFeedRow]
    let environment: RenderEnvironment
    let rowHeight: CGFloat

    var body: some View {
        let spacing = VideoFeedRow.spacing
        let rows = CGFloat(VideoFeedRow.tallVideoRows)
        let tallHeight = rowHeight * rows + spacing * (rows - 1)
        AsyncFeed(
            items: tiles, environment: environment,
            layout: .grid(columns: VideoFeedRow.columns, spacing: spacing, rowHeight: .fixed(rowHeight))
        ) { tile in
            TallVideoGridTile(tile: tile, videoAspectRatio: rowHeight / tallHeight)
        }
        .gridSpan { tile in
            if case .video = tile { return GridSpan(columns: 1, rows: VideoFeedRow.tallVideoRows) }
            return .one
        }
    }
}

// MARK: - Cell DSL

private struct TallVideoGridTile: RenderView {
    let tile: VideoFeedRow
    /// Width / height of a tall tile, so the video fills all of its rows.
    let videoAspectRatio: CGFloat

    var renderBody: VStackNode {
        VStackNode(alignment: .leading, spacing: 0) {
            if case .image(let item) = tile {
                AsyncImageNode(url: item.imageURL, aspectRatio: 1, contentMode: .fill)
                    .placeholder(thumbnail: item.thumbnailData)
                    .placeholder(blurHash: item.blurHash)
            }
            if case .video(_, let clip) = tile {
                AsyncVideoNode(url: clip.url, posterURL: clip.posterURL, aspectRatio: videoAspectRatio, contentMode: .fill)
                    .autoplay(.onVisible(threshold: 0.6))
                    .loop(true)
                    .muted(true)
            }
        }
    }
}
