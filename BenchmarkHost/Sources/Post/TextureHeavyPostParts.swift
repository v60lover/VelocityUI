// TextureHeavyPostParts.swift
//
// The heavy cell's extra parts in Texture's own style: a horizontal ASCollectionNode shelf inside
// the cell node (ASNetworkImageNode cards rounded at decode time, ASVideoNode cards that autoplay
// while visible), and reaction chips as ASTextNodes over a rounded background node.

@preconcurrency import AsyncDisplayKit
import AVFoundation
import UIKit

// @unchecked Sendable: Texture calls the data source on main; `cards` and `imageSource` never change.
final class TexturePostShelf: NSObject, @unchecked Sendable {
    let node: ASCollectionNode
    private let cards: [PostItem.ShelfCard]
    private let imageSource: any ImageSource

    /// Runs on Texture's background build thread, as nested collections do in Texture's own
    /// examples; the collection view itself is created later, on main.
    init(cards: [PostItem.ShelfCard], imageSource: any ImageSource) {
        self.cards = cards
        self.imageSource = imageSource
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = HeavyStyle.cardSpacing
        node = ASCollectionNode(collectionViewLayout: layout)
        super.init()
        node.dataSource = self
        node.delegate = self
        node.backgroundColor = .clear
        node.style.height = ASDimensionMake(HeavyStyle.cardSize.height)
        node.onDidLoad { loaded in
            MainActor.assumeIsolated {
                (loaded as? ASCollectionNode)?.view.showsHorizontalScrollIndicator = false
            }
        }
    }
}

extension TexturePostShelf: ASCollectionDataSource, ASCollectionDelegateFlowLayout {
    func numberOfSections(in collectionNode: ASCollectionNode) -> Int { 1 }

    func collectionNode(_ collectionNode: ASCollectionNode, numberOfItemsInSection section: Int) -> Int { cards.count }

    func collectionNode(_ collectionNode: ASCollectionNode, nodeBlockForItemAt indexPath: IndexPath) -> ASCellNodeBlock {
        let card = cards[indexPath.item]
        let source = imageSource
        return { TextureShelfCardNode(card: card, imageSource: source) }
    }

    func collectionNode(_ collectionNode: ASCollectionNode, constrainedSizeForItemAt indexPath: IndexPath) -> ASSizeRange {
        ASSizeRangeMake(HeavyStyle.cardSize, HeavyStyle.cardSize)
    }
}

// @unchecked Sendable: loadTask is touched only from Texture's main-thread callbacks.
private final class TextureShelfCardNode: ASCellNode, @unchecked Sendable {
    private let card: PostItem.ShelfCard
    private let imageSource: any ImageSource
    private let photo: ASNetworkImageNode?
    private let videoNode: ASVideoNode?
    private var loadTask: Task<Void, Never>?

    init(card: PostItem.ShelfCard, imageSource: any ImageSource) {
        self.card = card
        self.imageSource = imageSource
        let size = HeavyStyle.cardSize
        switch card.content {
        case .photo(let url):
            let n = ASNetworkImageNode()
            n.contentMode = .scaleAspectFill
            n.imageModificationBlock = { image, _ in
                TextureImageRounding.roundedCrop(image, to: size, cornerRadius: PostStyle.mediaCorner)
            }
            if imageSource is IdiomaticImageSource { n.url = url }
            photo = n
            videoNode = nil
        case .video(let video):
            let n = ASVideoNode()
            n.gravity = AVLayerVideoGravity.resizeAspectFill.rawValue
            n.shouldAutoplay = true
            n.shouldAutorepeat = true
            n.muted = true
            n.cornerRadius = PostStyle.mediaCorner
            n.clipsToBounds = true
            n.url = video.posterURL
            photo = nil
            videoNode = n
        }
        super.init()
        automaticallyManagesSubnodes = true
    }

    override func didEnterPreloadState() {
        super.didEnterPreloadState()
        MainActor.assumeIsolated {
            if let videoNode, case .video(let video) = card.content, videoNode.asset == nil {
                videoNode.asset = AVURLAsset(url: video.url)
            }
            guard let photo, !(imageSource is IdiomaticImageSource), case .photo(let url) = card.content else { return }
            let source = imageSource
            loadTask?.cancel()
            loadTask = Task { @MainActor in
                guard let data = await source.imageData(at: url), !Task.isCancelled else { return }
                photo.image = UIImage(data: data)
            }
        }
    }

    override func didExitPreloadState() {
        super.didExitPreloadState()
        MainActor.assumeIsolated {
            guard !(imageSource is IdiomaticImageSource) else { return }
            loadTask?.cancel()
            loadTask = nil
            photo?.image = nil
        }
    }

    override func layoutSpecThatFits(_ constrainedSize: ASSizeRange) -> ASLayoutSpec {
        let child: ASDisplayNode = photo ?? videoNode!
        child.style.preferredSize = HeavyStyle.cardSize
        return ASWrapperLayoutSpec(layoutElement: child)
    }
}

/// Ten chips: a rounded background node with the label centred over it.
struct TextureReactionChips {
    private let rows: [[(background: ASDisplayNode, label: ASTextNode)]]

    init(_ reactions: [PostItem.Reaction]) {
        rows = HeavyStyle.reactionRows(reactions).map { row in
            row.map { reaction in
                let background = ASDisplayNode()
                background.backgroundColor = HeavyStyle.chipFill
                background.cornerRadius = HeavyStyle.chipCorner
                background.style.preferredSize = HeavyStyle.chipSize
                let label = ASTextNode()
                label.attributedText = HeavyStyle.chipAttributed(reaction)
                label.maximumNumberOfLines = 1
                return (background, label)
            }
        }
    }

    var isEmpty: Bool { rows.isEmpty }

    func layoutSpec() -> ASLayoutSpec {
        let rowSpecs: [ASLayoutElement] = rows.map { row in
            let chips: [ASLayoutElement] = row.map { chip in
                ASOverlayLayoutSpec(child: chip.background,
                                    overlay: ASCenterLayoutSpec(centeringOptions: .XY, sizingOptions: [], child: chip.label))
            }
            return ASStackLayoutSpec(direction: .horizontal, spacing: HeavyStyle.chipSpacing, justifyContent: .start,
                                     alignItems: .center, children: chips)
        }
        return ASStackLayoutSpec(direction: .vertical, spacing: HeavyStyle.chipSpacing, justifyContent: .start,
                                 alignItems: .start, children: rowSpecs)
    }
}
