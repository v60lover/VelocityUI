// TexturePostFeed.swift
//
// Texture's own recipe: ASCellNode with automaticallyManagesSubnodes, layout specs built from
// stacks and a ratio spec, ASTextNode for attributed text, ASNetworkImageNode (PINRemoteImage)
// rounded at decode time with imageModificationBlock, ASVideoNode for video (autoplay, repeat,
// muted). Measurement and text layout run off main.

@preconcurrency import AsyncDisplayKit
import AVFoundation
import UIKit

final class TexturePostFeedViewController: ASDKViewController<ASCollectionNode> {
    private let posts: [PostItem]
    private let imageSource: any ImageSource
    private let harness: BenchmarkHarness
    private let orchestrator: BenchmarkOrchestrator?
    private var liveMetrics: LiveMetricsController?

    init(posts: [PostItem], imageSource: any ImageSource, harness: BenchmarkHarness, orchestrator: BenchmarkOrchestrator? = nil) {
        self.posts = posts
        self.imageSource = imageSource
        self.harness = harness
        self.orchestrator = orchestrator
        let layout = UICollectionViewFlowLayout()
        layout.minimumLineSpacing = 0
        let collectionNode = ASCollectionNode(collectionViewLayout: layout)
        super.init(node: collectionNode)
        title = "Texture — Posts"
        collectionNode.dataSource = self
        collectionNode.delegate = self
        // Same lead as the light Texture screen: about VelocityUI's 10-item working range.
        collectionNode.setTuningParameters(
            ASRangeTuningParameters(leadingBufferScreenfuls: 2, trailingBufferScreenfuls: 1),
            for: .full, rangeType: .preload)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        node.view.backgroundColor = .systemBackground
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        orchestrator?.scrollViewReady(node.view)
        if orchestrator == nil, liveMetrics == nil {
            let c = LiveMetricsController(scrollView: node.view, harness: harness, imageMode: LaunchArguments().imageMode, runtimeLabel: "Texture — Posts")
            c.start()
            liveMetrics = c
        }
    }
}

extension TexturePostFeedViewController: @preconcurrency ASCollectionDataSource, @preconcurrency ASCollectionDelegateFlowLayout {
    func numberOfSections(in collectionNode: ASCollectionNode) -> Int { 1 }

    func collectionNode(_ collectionNode: ASCollectionNode, numberOfItemsInSection section: Int) -> Int { posts.count }

    func collectionNode(_ collectionNode: ASCollectionNode, nodeBlockForItemAt indexPath: IndexPath) -> ASCellNodeBlock {
        let post = posts[indexPath.item]
        let source = imageSource
        return { TexturePostCellNode(post: post, imageSource: source) }
    }

    func collectionNode(_ collectionNode: ASCollectionNode, constrainedSizeForItemAt indexPath: IndexPath) -> ASSizeRange {
        let w = collectionNode.view.bounds.width > 0 ? collectionNode.view.bounds.width : UIScreen.main.bounds.width
        return ASSizeRangeMake(CGSize(width: w, height: 0), CGSize(width: w, height: .greatestFiniteMagnitude))
    }
}

// @unchecked Sendable: mutable state (loadTask) is touched only from Texture's main-thread callbacks.
private final class TexturePostCellNode: ASCellNode, @unchecked Sendable {
    private let post: PostItem
    private let imageSource: any ImageSource
    private let isIdiomatic: Bool
    private let avatar = ASNetworkImageNode()
    private let header = ASTextNode()
    private let ellipsis = ASImageNode()
    private let body = ASTextNode()
    private let tiles: [ASNetworkImageNode]
    private let videoNode: ASVideoNode?
    private let shelf: TexturePostShelf?
    private let chips: TextureReactionChips
    private let actionIcons: [ASImageNode]
    private let actionCounts: [ASTextNode?]
    private let hairline = ASDisplayNode()
    private var loadTask: Task<Void, Never>?
    private let placeholder = UIColor(white: 0.92, alpha: 1)

    init(post: PostItem, imageSource: any ImageSource) {
        self.post = post
        self.imageSource = imageSource
        self.isIdiomatic = imageSource is IdiomaticImageSource
        self.tiles = post.media.map { _ in ASNetworkImageNode() }
        self.videoNode = post.video.map { video in
            let node = ASVideoNode()
            node.gravity = AVLayerVideoGravity.resizeAspectFill.rawValue
            node.shouldAutoplay = true
            node.shouldAutorepeat = true
            node.muted = true
            // Video cannot be rounded at decode time; every runtime clips the player layer.
            node.cornerRadius = PostStyle.mediaCorner
            node.clipsToBounds = true
            node.url = video.posterURL
            return node
        }
        self.shelf = post.shelf.isEmpty ? nil : TexturePostShelf(cards: post.shelf, imageSource: imageSource)
        self.chips = TextureReactionChips(post.reactions)
        self.actionIcons = PostStyle.actionSymbols.map { symbol in
            let n = ASImageNode()
            n.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: PostStyle.iconSize))?
                .withTintColor(PostStyle.text, renderingMode: .alwaysOriginal)
            return n
        }
        self.actionCounts = PostStyle.actionCounts(post).map { count in
            guard count > 0 else { return nil }
            let n = ASTextNode()
            n.attributedText = PostStyle.countAttributed(count)
            return n
        }
        super.init()
        automaticallyManagesSubnodes = true

        avatar.style.preferredSize = CGSize(width: PostStyle.avatarSize, height: PostStyle.avatarSize)
        // No placeholder fill: the round crop happens on the image, so a fill would show as a square.
        avatar.imageModificationBlock = ASImageNodeRoundBorderModificationBlock(0, nil)

        header.attributedText = PostStyle.headerAttributed(post)
        header.maximumNumberOfLines = 1
        header.truncationMode = .byTruncatingTail
        header.style.flexShrink = 1
        header.style.flexGrow = 1
        ellipsis.image = UIImage(systemName: "ellipsis", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))?
            .withTintColor(PostStyle.text, renderingMode: .alwaysOriginal)

        body.attributedText = PostStyle.bodyAttributed(post)

        let corner = PostStyle.mediaCorner
        for tile in tiles {
            tile.contentMode = .scaleAspectFill
            // Shown only until the image arrives: a fill behind the transparent rounded corners
            // would make them look square.
            tile.backgroundColor = placeholder
            tile.delegate = self
            // Rounds at decode time, like the light Texture screen.
            tile.imageModificationBlock = { [weak tile] image, _ in
                TextureImageRounding.roundedCrop(image, to: tile?.calculatedSize ?? .zero, cornerRadius: corner)
            }
            tile.style.flexGrow = 1
            tile.style.flexBasis = ASDimensionMake(0)
        }

        hairline.backgroundColor = PostStyle.hairline
        hairline.style.height = ASDimensionMake(PostStyle.hairlineHeight)

        if isIdiomatic {
            // ASNetworkImageNode downloads once the cell enters the preload range.
            avatar.url = post.avatarURL
            for (tile, m) in zip(tiles, post.media) { tile.url = m.url }
        }
    }

    override func didEnterPreloadState() {
        super.didEnterPreloadState()
        MainActor.assumeIsolated {
            // ASVideoNode.setAsset asserts main thread, and cell nodes are built off main.
            if let videoNode, let video = post.video, videoNode.asset == nil {
                videoNode.asset = AVURLAsset(url: video.url)
            }
        }
        guard !isIdiomatic else { return }
        MainActor.assumeIsolated {
            loadTask?.cancel()
            let source = imageSource
            let urls = [post.avatarURL] + post.media.map(\.url)
            let nodes = [avatar] + tiles
            loadTask = Task { @MainActor in
                for (url, node) in zip(urls, nodes) {
                    guard let data = await source.imageData(at: url), !Task.isCancelled else { return }
                    node.image = UIImage(data: data)
                    node.backgroundColor = nil
                }
            }
        }
    }

    override func didExitPreloadState() {
        super.didExitPreloadState()
        MainActor.assumeIsolated {
            tiles.forEach { $0.backgroundColor = placeholder }
            guard !isIdiomatic else { return }
            loadTask?.cancel()
            loadTask = nil
            ([avatar] + tiles).forEach { $0.image = nil }
        }
    }

    override func layoutSpecThatFits(_ constrainedSize: ASSizeRange) -> ASLayoutSpec {
        let headerRow = ASStackLayoutSpec(direction: .horizontal, spacing: 8, justifyContent: .start,
                                          alignItems: .center, children: [header, ellipsis])
        var columnChildren: [ASLayoutElement] = [headerRow, body]
        if !tiles.isEmpty {
            columnChildren.append(ASRatioLayoutSpec(ratio: 1 / PostMediaGrid.boxAspect(post.media), child: mediaGrid()))
        }
        if let videoNode, let video = post.video {
            columnChildren.append(ASRatioLayoutSpec(ratio: 1 / CGFloat(video.aspectRatio), child: videoNode))
        }
        if let shelf { columnChildren.append(shelf.node) }
        if !chips.isEmpty { columnChildren.append(chips.layoutSpec()) }
        columnChildren.append(actionsRow())
        let column = ASStackLayoutSpec(direction: .vertical, spacing: PostStyle.columnSpacing,
                                       justifyContent: .start, alignItems: .stretch, children: columnChildren)
        column.style.flexShrink = 1
        column.style.flexGrow = 1

        let row = ASStackLayoutSpec(direction: .horizontal, spacing: PostStyle.gutter,
                                    justifyContent: .start, alignItems: .start, children: [avatar, column])
        let padded = ASInsetLayoutSpec(
            insets: UIEdgeInsets(top: PostStyle.verticalInset, left: PostStyle.sideInset,
                                 bottom: PostStyle.verticalInset, right: PostStyle.sideInset),
            child: row)
        return ASStackLayoutSpec(direction: .vertical, spacing: 0, justifyContent: .start,
                                 alignItems: .stretch, children: [padded, hairline])
    }

    private func mediaGrid() -> ASLayoutElement {
        let s = PostStyle.gridSpacing
        func stack(_ direction: ASStackLayoutDirection, _ children: [ASLayoutElement]) -> ASStackLayoutSpec {
            let spec = ASStackLayoutSpec(direction: direction, spacing: s, justifyContent: .start,
                                         alignItems: .stretch, children: children)
            spec.style.flexGrow = 1
            spec.style.flexBasis = ASDimensionMake(0)
            return spec
        }
        switch tiles.count {
        case 1: return tiles[0]
        case 2: return stack(.horizontal, [tiles[0], tiles[1]])
        case 3: return stack(.horizontal, [tiles[0], stack(.vertical, [tiles[1], tiles[2]])])
        default: return stack(.vertical, [stack(.horizontal, [tiles[0], tiles[1]]), stack(.horizontal, [tiles[2], tiles[3]])])
        }
    }

    private func actionsRow() -> ASLayoutElement {
        let pairs: [ASLayoutElement] = zip(actionIcons, actionCounts).map { icon, count in
            ASStackLayoutSpec(direction: .horizontal, spacing: PostStyle.actionInnerSpacing, justifyContent: .start,
                              alignItems: .center, children: [icon] + (count.map { [$0] } ?? []))
        }
        return ASStackLayoutSpec(direction: .horizontal, spacing: PostStyle.actionSpacing, justifyContent: .start,
                                 alignItems: .center, children: pairs)
    }
}

extension TexturePostCellNode: ASNetworkImageNodeDelegate {
    @objc func imageNode(_ imageNode: ASNetworkImageNode, didLoad image: UIImage, info: ASNetworkImageLoadInfo) {
        MainActor.assumeIsolated { imageNode.backgroundColor = nil }
    }
}
