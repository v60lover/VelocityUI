// VelocityUITagCardsRuntimeViewController.swift

import SwiftUI
import UIKit
import VelocityUI

/// Live-only demo for FlowStack, padding, background and overlay: a feed of cards, each with a
/// photo or a video (videos carry a "LIVE" badge in the top-right corner), a title and a
/// wrapping row of tag chips.
@MainActor
final class VelocityUITagCardsRuntimeViewController: UIViewController {
    private let items: [BenchmarkItem]
    private let harness: BenchmarkHarness
    private let environment = RenderEnvironment()
    private var liveMetrics: LiveMetricsController?

    init(items: [BenchmarkItem], harness: BenchmarkHarness) {
        self.items = items
        self.harness = harness
        super.init(nibName: nil, bundle: nil)
        title = "Tags and LIVE badge"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let hostVC = UIHostingController(rootView: TagCardFeedView(cards: TagCard.make(items), environment: environment))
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
            runtimeLabel: "VelocityUI-tag-cards")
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

struct TagCard: Identifiable, Sendable, Equatable {
    enum Media: Sendable, Equatable {
        case photo(BenchmarkItem)
        case live(VideoClip)
    }

    let id: Int
    let media: Media
    let title: String
    let tags: [String]

    private static let tagPool = [
        "swift", "ios", "calayer", "video", "feed", "grid", "textkit", "performance", "60fps",
        "concurrency", "layout", "design", "photography", "travel", "music", "live", "news", "sport",
    ]

    /// Every third card is a live video; tag count and choice vary per card (1 to 9 tags) so some
    /// rows wrap once, some several times and some not at all.
    static func make(_ items: [BenchmarkItem]) -> [TagCard] {
        items.enumerated().map { index, item in
            let tagCount = 1 + (index * 5) % 9
            let tags = (0..<tagCount).map { tagPool[(index * 7 + $0 * 3) % tagPool.count] }
            let media: Media = index % 3 == 1
                ? .live(VideoClip(url: VideoFeedRow.videoURLs[index % VideoFeedRow.videoURLs.count], posterURL: nil))
                : .photo(item)
            return TagCard(id: item.id, media: media, title: item.caption, tags: tags)
        }
    }
}

// MARK: - SwiftUI feed view

private struct TagCardFeedView: View {
    let cards: [TagCard]
    let environment: RenderEnvironment

    var body: some View {
        AsyncFeed(items: cards, environment: environment) { card in
            TagCardCell(card: card)
        }
    }
}

// MARK: - Cell DSL

private struct TagCardCell: RenderView {
    let card: TagCard

    private static let chipFont = VFontDescriptor(size: 14, weight: VFontDescriptor.regularWeight)
    private static let chipText = VColorDescriptor(red: 0.05, green: 0.35, blue: 0.85, alpha: 1)
    private static let chipFill = VColorDescriptor(red: 0.88, green: 0.93, blue: 1, alpha: 1)
    private static let badgeFont = VFontDescriptor(size: 12, weight: VFontDescriptor.boldWeight)
    private static let badgeFill = VColorDescriptor(red: 0.9, green: 0.1, blue: 0.15, alpha: 1)
    private static let titleFont = VFontDescriptor(size: 16, weight: VFontDescriptor.boldWeight)

    var renderBody: VStackNode {
        VStackNode(alignment: .leading, spacing: 8) {
            media
            TextNode(card.title, font: Self.titleFont, lineLimit: 2)
            FlowStackNode(spacing: 6, lineSpacing: 6) {
                for tag in card.tags {
                    TextNode("#\(tag)", font: Self.chipFont, color: Self.chipText)
                        .padding(VEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10))
                        .background(Self.chipFill, cornerRadius: 13)
                }
            }
        }
    }

    private var media: any RenderNode {
        switch card.media {
        case .photo(let item):
            return AsyncImageNode(url: item.imageURL, aspectRatio: 16.0 / 9.0, contentMode: .fill)
                .placeholder(blurHash: item.blurHash)
        case .live(let clip):
            return AsyncVideoNode(url: clip.url, posterURL: clip.posterURL, aspectRatio: 16.0 / 9.0, contentMode: .fill)
                .autoplay(.onVisible(threshold: 0.6))
                .loop(true)
                .muted(true)
                .overlay(alignment: .topTrailing) {
                    TextNode("LIVE", font: Self.badgeFont, color: .white)
                        .padding(VEdgeInsets(top: 3, leading: 7, bottom: 3, trailing: 7))
                        .background(Self.badgeFill, cornerRadius: 4)
                        .padding(10)
                }
        }
    }
}
