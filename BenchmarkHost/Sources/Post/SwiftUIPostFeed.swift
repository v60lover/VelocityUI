// SwiftUIPostFeed.swift
//
// One row view shared by the LazyVStack and List screens, written the plain SwiftUI way:
// stacks, Text(AttributedString), LazyImage (Nuke) or raw bytes, clipShape for rounding.

import NukeUI
import AVFoundation
import SwiftUI
import UIKit

final class SwiftUIPostFeedViewController: UIViewController {
    enum Container { case lazyVStack, list }

    private let posts: [PostItem]
    private let imageSource: any ImageSource
    private let harness: BenchmarkHarness
    private let orchestrator: BenchmarkOrchestrator?
    private let container: Container
    private var liveMetrics: LiveMetricsController?
    /// Row positions for the layout-jump count. LazyVStack rows are not views the app can
    /// query, so each row reports its own top; only in measured runs, to keep the picker plain.
    private lazy var rowTops: PostRowTopStore? = container == .lazyVStack && orchestrator != nil ? PostRowTopStore() : nil

    init(container: Container, posts: [PostItem], imageSource: any ImageSource, harness: BenchmarkHarness,
         orchestrator: BenchmarkOrchestrator? = nil) {
        self.container = container
        self.posts = posts
        self.imageSource = imageSource
        self.harness = harness
        self.orchestrator = orchestrator
        super.init(nibName: nil, bundle: nil)
        title = container == .list ? "SwiftUI List — Posts" : "SwiftUI LazyVStack — Posts"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let root = SwiftUIPostFeedView(container: container, posts: posts, imageSource: imageSource, rowTops: rowTops)
        let hostVC = UIHostingController(rootView: root)
        addChild(hostVC)
        hostVC.view.frame = view.bounds
        hostVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hostVC.view)
        hostVC.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard let sv = view.firstScrollView else { return }
        if let store = rowTops { orchestrator?.rowTops = { store.tops } }
        orchestrator?.scrollViewReady(sv)
        if orchestrator == nil, liveMetrics == nil {
            let c = LiveMetricsController(scrollView: sv, harness: harness, imageMode: LaunchArguments().imageMode, runtimeLabel: title ?? "SwiftUI")
            c.start()
            liveMetrics = c
        }
    }
}

private struct SwiftUIPostFeedView: View {
    let container: SwiftUIPostFeedViewController.Container
    let posts: [PostItem]
    let imageSource: any ImageSource
    let rowTops: PostRowTopStore?

    var body: some View {
        switch container {
        case .lazyVStack:
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(posts) { post in
                        SwiftUIPostRow(post: post, imageSource: imageSource)
                            .reportingTop(of: post.id, to: rowTops)
                    }
                }
                .coordinateSpace(.named(PostRowTopStore.space))
            }
        case .list:
            List(posts) { post in
                SwiftUIPostRow(post: post, imageSource: imageSource)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())
            }
            .listStyle(.plain)
            .selectionDisabled()
        }
    }
}

struct SwiftUIPostRow: View {
    let post: PostItem
    let imageSource: any ImageSource

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: PostStyle.gutter) {
                SwiftUIPostImage(url: post.avatarURL, imageSource: imageSource)
                    .frame(width: PostStyle.avatarSize, height: PostStyle.avatarSize)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: PostStyle.columnSpacing) {
                    HStack(spacing: 8) {
                        Text(header).lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color(PostStyle.text))
                    }
                    Text(bodyText)
                        .fixedSize(horizontal: false, vertical: true)
                    if !post.media.isEmpty {
                        SwiftUIPostMedia(media: post.media, imageSource: imageSource)
                    }
                    if let video = post.video {
                        SwiftUIPostVideo(video: video, imageSource: imageSource)
                    }
                    if !post.shelf.isEmpty {
                        SwiftUIPostShelf(cards: post.shelf, imageSource: imageSource)
                    }
                    if !post.reactions.isEmpty {
                        SwiftUIReactions(reactions: post.reactions)
                    }
                    actions
                }
            }
            .padding(.vertical, PostStyle.verticalInset)
            .padding(.horizontal, PostStyle.sideInset)
            Rectangle()
                .fill(Color(PostStyle.hairline))
                .frame(height: PostStyle.hairlineHeight)
        }
    }

    private var header: AttributedString {
        var s = AttributedString(post.headerText)
        s.font = Font(PostStyle.bodyFont)
        s.foregroundColor = Color(PostStyle.secondary)
        if let r = Range(NSRange(location: 0, length: post.authorName.utf16.count), in: s) {
            s[r].font = Font(PostStyle.nameFont)
            s[r].foregroundColor = Color(PostStyle.text)
        }
        return s
    }

    private var bodyText: AttributedString {
        var s = AttributedString(post.body)
        s.font = Font(PostStyle.bodyFont)
        s.foregroundColor = Color(PostStyle.text)
        for span in post.spans {
            guard let r = Range(NSRange(location: span.location, length: span.length), in: s) else { continue }
            switch span.kind {
            case .mention, .hashtag, .link: s[r].foregroundColor = Color(PostStyle.link)
            case .bold: s[r].font = Font(HeavyStyle.boldFont)
            case .italic: s[r].font = Font(HeavyStyle.italicFont)
            case .code:
                s[r].font = Font(HeavyStyle.codeFont)
                s[r].foregroundColor = Color(HeavyStyle.codeColor)
                s[r].backgroundColor = Color(HeavyStyle.codeFill)
            }
        }
        return s
    }

    private var actions: some View {
        HStack(spacing: PostStyle.actionSpacing) {
            ForEach(Array(zip(PostStyle.actionSymbols, PostStyle.actionCounts(post))), id: \.0) { symbol, count in
                HStack(spacing: PostStyle.actionInnerSpacing) {
                    Image(systemName: symbol)
                        .font(.system(size: PostStyle.iconSize))
                        .foregroundStyle(Color(PostStyle.text))
                    if count > 0 {
                        Text(PostCount.short(count))
                            .font(Font(PostStyle.metaFont))
                            .foregroundStyle(Color(PostStyle.count))
                    }
                }
            }
        }
    }
}

private struct SwiftUIPostMedia: View {
    let media: [PostItem.Media]
    let imageSource: any ImageSource

    var body: some View {
        grid.aspectRatio(PostMediaGrid.boxAspect(media), contentMode: .fit)
    }

    @ViewBuilder
    private var grid: some View {
        let s = PostStyle.gridSpacing
        switch media.count {
        case 1:
            tile(0)
        case 2:
            HStack(spacing: s) { tile(0); tile(1) }
        case 3:
            HStack(spacing: s) { tile(0); VStack(spacing: s) { tile(1); tile(2) } }
        default:
            VStack(spacing: s) {
                HStack(spacing: s) { tile(0); tile(1) }
                HStack(spacing: s) { tile(2); tile(3) }
            }
        }
    }

    private func tile(_ i: Int) -> some View {
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { SwiftUIPostImage(url: media[i].url, imageSource: imageSource) }
            .clipShape(RoundedRectangle(cornerRadius: PostStyle.mediaCorner))
    }
}

/// Poster under an AVPlayerLayer that plays while the row is on screen (onAppear/onDisappear),
/// the common SwiftUI recipe: VideoPlayer has no autoplay, mute or loop of its own.
private struct SwiftUIPostVideo: View {
    let video: PostItem.Video
    let imageSource: any ImageSource
    @State private var player: PostLoopingPlayer?

    var body: some View {
        Color.clear
            .aspectRatio(video.aspectRatio, contentMode: .fit)
            .overlay { SwiftUIPostImage(url: video.posterURL, imageSource: imageSource) }
            .overlay { if let player { SwiftUIPlayerLayer(player: player.player) } }
            .clipShape(RoundedRectangle(cornerRadius: PostStyle.mediaCorner))
            .onAppear { player = PostLoopingPlayer(url: video.url) }
            .onDisappear {
                player?.stop()
                player = nil
            }
    }
}

struct SwiftUIPlayerLayer: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PostPlayerLayerView {
        let view = PostPlayerLayerView()
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PostPlayerLayerView, context: Context) {
        view.playerLayer.player = player
    }
}

/// Idiomatic mode: NukeUI's LazyImage. Raw mode: bytes from the shared RawImageSource, decoded
/// with UIImage(data:) — the same naive path the light feed's raw mode uses.
struct SwiftUIPostImage: View {
    let url: URL
    let imageSource: any ImageSource
    @State private var raw: UIImage?

    private static let placeholder = Color(white: 0.92)

    var body: some View {
        if imageSource is IdiomaticImageSource {
            LazyImage(url: url) { state in
                if let image = state.image {
                    image.resizable().scaledToFill()
                } else {
                    Self.placeholder
                }
            }
            .pipeline(.benchmark)
        } else {
            Group {
                if let raw {
                    Image(uiImage: raw).resizable().scaledToFill()
                } else {
                    Self.placeholder
                }
            }
            .task(id: url) {
                guard let data = await imageSource.imageData(at: url) else { return }
                raw = UIImage(data: data)
            }
        }
    }
}

/// Content-space row tops, written by the rows themselves; read by `LayoutJumpMonitor`.
@MainActor
final class PostRowTopStore {
    static let space = "postFeed"
    var tops: [Int: CGFloat] = [:]
}

private extension View {
    /// Fires only when the row's layout changes, not on every scrolled frame.
    @ViewBuilder
    func reportingTop(of id: Int, to store: PostRowTopStore?) -> some View {
        if let store {
            onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(PostRowTopStore.space)).minY } action: { store.tops[id] = $0 }
        } else {
            self
        }
    }
}
