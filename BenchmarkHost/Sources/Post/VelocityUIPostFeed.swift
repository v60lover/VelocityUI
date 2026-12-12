// VelocityUIPostFeed.swift
//
// Asymmetry: VelocityUI's HStackNode gives each non-text child the width still free, so two
// photos side by side need explicit frames. The screen passes the text-column width in once;
// the other runtimes split the width with their own layout systems.

import SwiftUI
import UIKit
@_spi(Diagnostics) import VelocityUI

@MainActor
final class VelocityUIPostFeedViewController: UIViewController {
    private let posts: [PostItem]
    private let harness: BenchmarkHarness
    private let orchestrator: BenchmarkOrchestrator?
    private let environment: RenderEnvironment
    private var liveMetrics: LiveMetricsController?

    init(posts: [PostItem], harness: BenchmarkHarness, orchestrator: BenchmarkOrchestrator? = nil) {
        self.posts = posts
        self.harness = harness
        self.orchestrator = orchestrator
        self.environment = RenderEnvironment(diagnostics: RenderDiagnostics(
            contentDelivery: { kind in
                switch kind {
                case .fromGrayPlaceholder: harness.recordGrayToImageTransition()
                case .fromThumbnailPlaceholder: harness.recordThumbnailToImageTransition()
                }
            },
            pipelineTaskSpawn: { harness.recordPipelineTaskSpawn() }
        ))
        super.init(nibName: nil, bundle: nil)
        title = "VelocityUI — Posts"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let columnWidth = PostStyle.columnWidth(cellWidth: view.bounds.width)
        // Spacing 0: AsyncFeed defaults to 8 pt between rows; the other runtimes have none.
        let feed = AsyncFeed(items: posts, environment: environment, layout: .vertical(spacing: 0)) { post in
            VelocityUIPostCell(post: post, columnWidth: columnWidth)
        }
        .prefetchWindow(ahead: 10, behind: 5)
        // A representable stops at the safe area; List and UIScrollView scroll beneath the home
        // indicator and the nav bar, so the feed must too or its bottom 34 pt stay blank.
        .ignoresSafeArea()
        let hostVC = UIHostingController(rootView: feed)
        addChild(hostVC)
        hostVC.view.frame = view.bounds
        hostVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hostVC.view)
        hostVC.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard let scrollView = view.firstScrollView else { return }
        orchestrator?.rowTops = { [weak scrollView] in
            (scrollView as? FeedScrollView<PostItem>)?.debugMountedItemTops() ?? [:]
        }
        orchestrator?.scrollViewReady(scrollView)
        if orchestrator == nil, liveMetrics == nil {
            let c = LiveMetricsController(scrollView: scrollView, harness: harness, imageMode: LaunchArguments().imageMode, runtimeLabel: "VelocityUI — Posts")
            c.start()
            liveMetrics = c
        }
    }
}

struct VelocityUIPostCell: RenderView {
    let post: PostItem
    let columnWidth: CGFloat

    var renderBody: VStackNode {
        VStackNode(alignment: .leading, spacing: 0) {
            HStackNode(alignment: .top, spacing: PostStyle.gutter) {
                AsyncImageNode(url: post.avatarURL, aspectRatio: 1, contentMode: .fill)
                    .cornerRadius(PostStyle.avatarSize / 2)
                    .frame(width: PostStyle.avatarSize, height: PostStyle.avatarSize)
                column
            }
            .padding(VEdgeInsets(top: PostStyle.verticalInset, leading: PostStyle.sideInset,
                                 bottom: PostStyle.verticalInset, trailing: PostStyle.sideInset))
            SpacerNode(minLength: PostStyle.hairlineHeight).background(VPostStyle.hairline)
        }
    }

    private var column: VStackNode {
        VStackNode(alignment: .leading, spacing: PostStyle.columnSpacing) {
            HStackNode(alignment: .center, spacing: 8) {
                TextNode(post.headerText, font: VPostStyle.body, color: VPostStyle.secondary, lineLimit: 1,
                         lineBreakMode: .byTruncatingTail, runs: headerRuns)
                SpacerNode()
                VPostStyle.icon("ellipsis", 15, .semibold, clampHeight: false)
            }
            TextNode(post.body, font: VPostStyle.body, color: VPostStyle.text, runs: bodyRuns)
            if !post.media.isEmpty { media }
            if let video = post.video { videoNode(video) }
            if !post.shelf.isEmpty { shelf }
            if !post.reactions.isEmpty { reactions }
            actions
        }
    }

    private var headerRuns: [TextRun] {
        let nameLength = post.authorName.utf16.count
        return [
            TextRun(length: nameLength, font: VPostStyle.name, color: VPostStyle.text),
            TextRun(length: post.headerText.utf16.count - nameLength, font: VPostStyle.body, color: VPostStyle.secondary),
        ]
    }

    private var bodyRuns: [TextRun] {
        var runs: [TextRun] = []
        var cursor = 0
        for span in post.spans {
            if span.location > cursor {
                runs.append(TextRun(length: span.location - cursor, font: VPostStyle.body, color: VPostStyle.text))
            }
            runs.append(Self.run(for: span))
            cursor = span.location + span.length
        }
        let total = post.body.utf16.count
        if cursor < total { runs.append(TextRun(length: total - cursor, font: VPostStyle.body, color: VPostStyle.text)) }
        return runs
    }

    private static func run(for span: PostItem.Span) -> TextRun {
        switch span.kind {
        case .mention, .hashtag, .link: TextRun(length: span.length, font: VPostStyle.body, color: VPostStyle.link)
        case .bold: TextRun(length: span.length, font: VPostStyle.bold, color: VPostStyle.text)
        case .italic: TextRun(length: span.length, font: VPostStyle.italic, color: VPostStyle.text)
        case .code: TextRun(length: span.length, font: VPostStyle.code, color: VPostStyle.codeColor,
                            backgroundColor: VPostStyle.codeFill)
        }
    }

    private var shelf: any RenderNode {
        ShelfNode(items: post.shelf, id: \.id) { card in Self.shelfCard(card) }
            .shelfHeight(HeavyStyle.cardSize.height)
            .cardWidth(HeavyStyle.cardSize.width)
    }

    /// Shelf videos play from the first visible pixel, like the other runtimes' display callbacks.
    private static func shelfCard(_ card: PostItem.ShelfCard) -> any RenderNode {
        let size = HeavyStyle.cardSize
        switch card.content {
        case .photo(let url):
            return AsyncImageNode(url: url, aspectRatio: size.width / size.height, contentMode: .fill)
                .cornerRadius(PostStyle.mediaCorner)
                .frame(width: size.width, height: size.height)
        case .video(let v):
            return AsyncVideoNode(url: v.url, posterURL: v.posterURL, aspectRatio: size.width / size.height, contentMode: .fill)
                .cornerRadius(PostStyle.mediaCorner)
                .autoplay(.onVisible(threshold: 0.01))
                .muted(true)
                .loop(true)
                .frame(width: size.width, height: size.height)
        }
    }

    private var reactions: VStackNode {
        VStackNode(alignment: .leading, spacing: HeavyStyle.chipSpacing) {
            for row in HeavyStyle.reactionRows(post.reactions) {
                HStackNode(alignment: .center, spacing: HeavyStyle.chipSpacing) {
                    for reaction in row {
                        TextNode(reaction.label, font: VPostStyle.chip, color: VPostStyle.count, lineLimit: 1)
                            .frame(width: HeavyStyle.chipSize.width, height: HeavyStyle.chipSize.height)
                            .background(VPostStyle.chipFill, cornerRadius: HeavyStyle.chipCorner)
                    }
                }
            }
        }
    }

    private func photo(_ m: PostItem.Media, _ frame: CGRect) -> any RenderNode {
        AsyncImageNode(url: m.url, aspectRatio: frame.width / frame.height, contentMode: .fill)
            .cornerRadius(PostStyle.mediaCorner)
            .frame(width: frame.width, height: frame.height)
    }

    /// Plays from the first visible pixel, like the other runtimes' appear/display callbacks.
    private func videoNode(_ v: PostItem.Video) -> any RenderNode {
        AsyncVideoNode(url: v.url, posterURL: v.posterURL, aspectRatio: v.aspectRatio, contentMode: .fill)
            .cornerRadius(PostStyle.mediaCorner)
            .autoplay(.onVisible(threshold: 0.01))
            .muted(true)
            .loop(true)
            .frame(width: columnWidth, height: (columnWidth / v.aspectRatio).rounded())
    }

    private var media: any RenderNode {
        let m = post.media
        let f = PostMediaGrid.frames(count: m.count, width: columnWidth, aspect: PostMediaGrid.boxAspect(m))
        let s = PostStyle.gridSpacing
        switch m.count {
        case 1:
            return photo(m[0], f[0])
        case 2:
            return HStackNode(alignment: .top, spacing: s) { photo(m[0], f[0]); photo(m[1], f[1]) }
        case 3:
            return HStackNode(alignment: .top, spacing: s) {
                photo(m[0], f[0])
                VStackNode(alignment: .leading, spacing: s) { photo(m[1], f[1]); photo(m[2], f[2]) }
            }
        default:
            return VStackNode(alignment: .leading, spacing: s) {
                HStackNode(alignment: .top, spacing: s) { photo(m[0], f[0]); photo(m[1], f[1]) }
                HStackNode(alignment: .top, spacing: s) { photo(m[2], f[2]); photo(m[3], f[3]) }
            }
        }
    }

    private var actions: HStackNode {
        let counts = PostStyle.actionCounts(post)
        return HStackNode(alignment: .center, spacing: PostStyle.actionSpacing) {
            for (symbol, count) in zip(PostStyle.actionSymbols, counts) {
                HStackNode(alignment: .center, spacing: PostStyle.actionInnerSpacing) {
                    VPostStyle.icon(symbol, PostStyle.iconSize, .regular)
                    if count > 0 {
                        TextNode(PostCount.short(count), font: VPostStyle.meta, color: VPostStyle.count, lineLimit: 1)
                    }
                }
            }
        }
    }
}

/// PostStyle's UIKit fonts and colours as VelocityUI descriptors.
enum VPostStyle {
    static let body = font(PostStyle.bodyFont, .regular)
    static let name = font(PostStyle.nameFont, .semibold)
    static let meta = font(PostStyle.metaFont, .regular)
    static let text = color(PostStyle.text)
    static let secondary = color(PostStyle.secondary)
    static let count = color(PostStyle.count)
    static let link = color(PostStyle.link)
    static let hairline = color(PostStyle.hairline)
    static let bold = font(HeavyStyle.boldFont, .semibold)
    static let italic = VFontDescriptor(size: HeavyStyle.italicFont.pointSize, weight: body.weight, traits: .italic)
    static let code = VFontDescriptor(size: HeavyStyle.codeFont.pointSize, weight: body.weight, family: HeavyStyle.codeFamily)
    static let codeColor = color(HeavyStyle.codeColor)
    static let codeFill = color(HeavyStyle.codeFill)
    static let chip = font(HeavyStyle.chipFont, .regular)
    static let chipFill = color(HeavyStyle.chipFill)

    /// UIKit and SwiftUI size a symbol by font point size; IconNode aspect-fits it in a square box.
    /// A box as wide as the symbol gives the same glyph. `clampHeight` frames it to the symbol's
    /// height so a row of wide icons is no taller than in UIKit; off for the flat ellipsis, whose
    /// dots the frame would clip.
    static func icon(_ symbol: String, _ pointSize: CGFloat, _ weight: UIImage.SymbolWeight,
                     clampHeight: Bool = true) -> any RenderNode {
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let size = UIImage(systemName: symbol, withConfiguration: config)?.size ?? CGSize(width: pointSize, height: pointSize)
        let box = max(size.width, size.height)
        let vWeight = VIconWeight(rawValue: weight.rawValue) ?? .regular
        let node = IconNode(systemName: symbol, size: box, weight: vWeight, tint: text)
        return clampHeight ? node.frame(width: size.width, height: size.height) : node
    }

    /// VFontDescriptor stores a UIFont.Weight as its Double bit pattern (see MastodonClient Style).
    private static func font(_ f: UIFont, _ weight: UIFont.Weight) -> VFontDescriptor {
        VFontDescriptor(size: f.pointSize, weight: Int(Int64(bitPattern: Double(weight.rawValue).bitPattern)))
    }

    private static func color(_ c: UIColor) -> VColorDescriptor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return VColorDescriptor(red: r, green: g, blue: b, alpha: a)
    }
}
