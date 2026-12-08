// VelocityUIVideoFeedRuntimeViewController.swift

import SwiftUI
import UIKit
import VelocityUI

/// Live-only demo for video (VelocityUI-ns55.6): image rows mixed with 16:9 and 9:16 video rows
/// and one shelf of video cards. Clips carry no `posterURL`: the poster is the generated first
/// frame, so the poster-to-video switch is seamless.
@MainActor
final class VelocityUIVideoFeedRuntimeViewController: UIViewController {
    private let rows: [VideoFeedRow]
    private let environment = RenderEnvironment()

    init(items: [BenchmarkItem]) {
        self.rows = VideoFeedRow.mix(items)
        super.init(nibName: nil, bundle: nil)
        title = "VelocityUI — Video feed"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let hostVC = UIHostingController(rootView: VideoFeedView(rows: rows, environment: environment))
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
    let aspectRatio: Double
}

enum VideoFeedRow: Identifiable, Sendable, Equatable {
    case image(BenchmarkItem)
    case video(id: Int, clip: VideoClip, caption: String)
    case shelf(id: Int, clips: [VideoClip])

    var id: Int {
        switch self {
        case .image(let item): return item.id
        case .video(let id, _, _): return 1_000_000 + id
        case .shelf(let id, _): return 2_000_000 + id
        }
    }

    private static let videoURLs: [URL] = [
        "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4",
        "https://test-videos.co.uk/vids/jellyfish/mp4/h264/360/Jellyfish_360_10s_1MB.mp4",
        "https://test-videos.co.uk/vids/sintel/mp4/h264/360/Sintel_360_10s_1MB.mp4",
        "https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4",
        "https://interactive-examples.mdn.mozilla.net/media/cc0-videos/friday.mp4",
    ].compactMap(URL.init(string:))

    static let shelfHeight: CGFloat = 220
    static let cardWidth: CGFloat = 124

    /// A video row after every two image rows, alternating 16:9 and 9:16; a shelf of video cards
    /// after every eighth. No clip has a hosted poster of its own, so none gets a `posterURL`.
    static func mix(_ items: [BenchmarkItem]) -> [VideoFeedRow] {
        var result: [VideoFeedRow] = []
        var clipNumber = 0
        func clip(aspect: Double) -> VideoClip {
            defer { clipNumber += 1 }
            return VideoClip(url: videoURLs[clipNumber % videoURLs.count], posterURL: nil, aspectRatio: aspect)
        }
        for (index, item) in items.enumerated() {
            result.append(.image(item))
            guard (index + 1) % 2 == 0 else { continue }
            let portrait = (index / 2) % 2 == 1
            result.append(.video(id: index, clip: clip(aspect: portrait ? 9.0 / 16 : 16.0 / 9), caption: item.caption))
            if (index + 1) % 8 == 0 {
                let clips = (0..<6).map { _ in clip(aspect: 9.0 / 16) }
                result.append(.shelf(id: index, clips: clips))
            }
        }
        return result
    }
}

// MARK: - SwiftUI feed view

private struct VideoFeedView: View {
    let rows: [VideoFeedRow]
    let environment: RenderEnvironment

    var body: some View {
        AsyncFeed(items: rows, environment: environment) { row in
            VideoBenchmarkCell(row: row)
        }
        .prefetchWindow(ahead: 6, behind: 3)
    }
}

// MARK: - Cell DSL

private struct VideoBenchmarkCell: RenderView {
    let row: VideoFeedRow

    var renderBody: VStackNode {
        VStackNode(alignment: .leading, spacing: 8) {
            if case .image(let item) = row {
                AsyncImageNode(url: item.imageURL, aspectRatio: CGFloat(item.aspectRatio), contentMode: .fill)
                    .cornerRadius(CGFloat(item.cornerRadius))
                    .placeholder(thumbnail: item.thumbnailData)
                    .placeholder(blurHash: item.blurHash)
            }
            if case .video(_, let clip, let caption) = row {
                videoNode(clip)
                TextNode(caption, font: .body).lineLimit(2)
            }
            if case .shelf(_, let clips) = row {
                TextNode("Video shelf", font: VFontDescriptor(size: 20, weight: VFontDescriptor.boldWeight))
                ShelfNode(items: Array(clips.enumerated()), id: \.offset) { entry in
                    videoNode(entry.element)
                }
                .shelfHeight(VideoFeedRow.shelfHeight)
                .cardWidth(VideoFeedRow.cardWidth)
            }
        }
    }

    private func videoNode(_ clip: VideoClip) -> AsyncVideoNode {
        AsyncVideoNode(
            url: clip.url, posterURL: clip.posterURL, aspectRatio: CGFloat(clip.aspectRatio), contentMode: .fill)
            .cornerRadius(12)
            .autoplay(.onVisible(threshold: 0.6))
            .loop(true)
            .muted(true)
    }
}
