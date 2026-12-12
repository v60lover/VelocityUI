// UIKitHeavyPostParts.swift
//
// The heavy cell's extra parts in plain UIKit: a horizontal UICollectionView shelf inside the
// post cell, and reaction chips as UILabels rounded with layer.cornerRadius.

import UIKit

/// UIKit has no image loader of its own: the out-of-the-box path is URLSession + UIImage(data:).
enum UIKitPostImage {
    @MainActor
    static func load(_ url: URL, imageSource: any ImageSource) async -> UIImage? {
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return UIImage(data: data)
    }
}

/// A card's video plays while the card is displayed in the shelf and the post is on screen.
final class PostShelfView: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    private let collectionView: UICollectionView
    private var cards: [PostItem.ShelfCard] = []
    private var imageSource: (any ImageSource)?
    private var isOnScreen = false

    override init(frame: CGRect) {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.itemSize = HeavyStyle.cardSize
        layout.minimumLineSpacing = HeavyStyle.cardSpacing
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.backgroundColor = .clear
        collectionView.register(ShelfCardCell.self, forCellWithReuseIdentifier: ShelfCardCell.reuseID)
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.frame = bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(collectionView)
        heightAnchor.constraint(equalToConstant: HeavyStyle.cardSize.height).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(cards: [PostItem.ShelfCard], imageSource: any ImageSource) {
        self.cards = cards
        self.imageSource = imageSource
        collectionView.contentOffset = .zero
        collectionView.reloadData()
    }

    func setOnScreen(_ onScreen: Bool) {
        isOnScreen = onScreen
        for case let cell as ShelfCardCell in collectionView.visibleCells {
            onScreen ? cell.startVideo() : cell.stopVideo()
        }
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { cards.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ShelfCardCell.reuseID, for: indexPath) as! ShelfCardCell
        if let imageSource { cell.configure(cards[indexPath.item], imageSource: imageSource) }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if isOnScreen { (cell as? ShelfCardCell)?.startVideo() }
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ShelfCardCell)?.stopVideo()
    }
}

private final class ShelfCardCell: UICollectionViewCell {
    static let reuseID = "ShelfCardCell"
    private let photo = UIImageView()
    private let videoView = PostVideoView()
    private var video: PostItem.Video?
    private var load: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        photo.contentMode = .scaleAspectFill
        photo.clipsToBounds = true
        photo.layer.cornerRadius = PostStyle.mediaCorner
        photo.backgroundColor = UIColor(white: 0.92, alpha: 1)
        for v in [photo, videoView] as [UIView] {
            v.frame = contentView.bounds
            v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            contentView.addSubview(v)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        load?.cancel()
        photo.image = nil
        videoView.poster.image = nil
        stopVideo()
    }

    func configure(_ card: PostItem.ShelfCard, imageSource: any ImageSource) {
        if case .video(let v) = card.content { video = v } else { video = nil }
        photo.isHidden = video != nil
        videoView.isHidden = video == nil
        let target = video == nil ? photo : videoView.poster
        let url = card.imageURL
        load = Task { @MainActor [weak target] in
            let image = await UIKitPostImage.load(url, imageSource: imageSource)
            guard !Task.isCancelled else { return }
            target?.image = image
        }
    }

    func startVideo() {
        guard let video, videoView.player == nil else { return }
        videoView.player = PostLoopingPlayer(url: video.url)
    }

    func stopVideo() {
        videoView.player?.stop()
        videoView.player = nil
    }
}

/// Two rows of five fixed-size chips.
final class PostReactionsView: UIView {
    private let labels: [UILabel] = (0..<HeavyStyle.reactionCount).map { _ in
        let l = UILabel()
        l.textAlignment = .center
        l.backgroundColor = HeavyStyle.chipFill
        l.layer.cornerRadius = HeavyStyle.chipCorner
        l.clipsToBounds = true
        l.translatesAutoresizingMaskIntoConstraints = false
        l.widthAnchor.constraint(equalToConstant: HeavyStyle.chipSize.width).isActive = true
        l.heightAnchor.constraint(equalToConstant: HeavyStyle.chipSize.height).isActive = true
        return l
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        let per = HeavyStyle.reactionsPerRow
        let rows = stride(from: 0, to: labels.count, by: per).map { i -> UIStackView in
            let row = UIStackView(arrangedSubviews: Array(labels[i..<min(i + per, labels.count)]))
            row.spacing = HeavyStyle.chipSpacing
            return row
        }
        let stack = UIStackView(arrangedSubviews: rows)
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = HeavyStyle.chipSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ reactions: [PostItem.Reaction]) {
        for (label, reaction) in zip(labels, reactions) {
            label.attributedText = HeavyStyle.chipAttributed(reaction)
        }
    }
}
