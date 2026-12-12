// UICollectionViewPostFeed.swift
//
// The standard UIKit recipe: compositional layout with estimated heights, a self-sizing Auto
// Layout cell built from stack views, UILabel attributed text, UIImageView rounded with
// layer.cornerRadius, Nuke for images plus UICollectionView prefetching.

import Nuke
import UIKit

final class UICollectionViewPostFeedViewController: UIViewController {
    private let posts: [PostItem]
    private let imageSource: any ImageSource
    private let harness: BenchmarkHarness
    private let orchestrator: BenchmarkOrchestrator?
    private var dataSource: UICollectionViewDiffableDataSource<Int, PostItem.ID>!
    private var collectionView: UICollectionView!
    private var liveMetrics: LiveMetricsController?
    private lazy var prefetcher = ImagePrefetcher(pipeline: .benchmark)
    private var isIdiomatic: Bool { imageSource is IdiomaticImageSource }

    init(posts: [PostItem], imageSource: any ImageSource, harness: BenchmarkHarness, orchestrator: BenchmarkOrchestrator? = nil) {
        self.posts = posts
        self.imageSource = imageSource
        self.harness = harness
        self.orchestrator = orchestrator
        super.init(nibName: nil, bundle: nil)
        title = "UICollectionView — Posts"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(300))
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let layout = UICollectionViewCompositionalLayout(section: NSCollectionLayoutSection(group: group))
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .systemBackground
        collectionView.prefetchDataSource = self
        collectionView.delegate = self
        view.addSubview(collectionView)

        let posts = self.posts
        let imageSource = self.imageSource
        let registration = UICollectionView.CellRegistration<PostCollectionCell, PostItem.ID> { cell, _, id in
            cell.configure(post: posts[id], imageSource: imageSource)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, indexPath, id in
            cv.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
        }
        var snapshot = NSDiffableDataSourceSnapshot<Int, PostItem.ID>()
        snapshot.appendSections([0])
        snapshot.appendItems(posts.map(\.id))
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        orchestrator?.scrollViewReady(collectionView)
        if orchestrator == nil, liveMetrics == nil {
            let c = LiveMetricsController(scrollView: collectionView, harness: harness, imageMode: LaunchArguments().imageMode, runtimeLabel: "UICollectionView — Posts")
            c.start()
            liveMetrics = c
        }
    }

    private func urls(_ indexPaths: [IndexPath]) -> [URL] {
        indexPaths.filter { $0.item < posts.count }.flatMap { ip -> [URL] in
            let post = posts[ip.item]
            return [post.avatarURL] + post.media.map(\.url) + (post.video.map { [$0.posterURL] } ?? [])
                + post.shelf.map(\.imageURL)
        }
    }
}

extension UICollectionViewPostFeedViewController: UICollectionViewDataSourcePrefetching {
    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        guard isIdiomatic else { return }
        prefetcher.startPrefetching(with: urls(indexPaths))
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        guard isIdiomatic else { return }
        prefetcher.stopPrefetching(with: urls(indexPaths))
    }
}

/// Players run only while a cell is on screen: created in willDisplay, torn down in didEndDisplaying.
extension UICollectionViewPostFeedViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? PostCollectionCell)?.startVideo()
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? PostCollectionCell)?.stopVideo()
    }
}

// MARK: - Cell

private final class PostCollectionCell: UICollectionViewCell {
    private let avatar = UIImageView()
    private let headerLabel = UILabel()
    private let bodyLabel = UILabel()
    private let mediaView = PostMediaGridView()
    private var mediaAspect: NSLayoutConstraint?
    private let videoView = PostVideoView()
    private var video: PostItem.Video?
    private let shelfView = PostShelfView()
    private let reactionsView = PostReactionsView()
    private var countLabels: [UILabel] = []
    private var loads: [Task<Void, Never>] = []
    private var postID = -1

    override init(frame: CGRect) {
        super.init(frame: frame)
        avatar.contentMode = .scaleAspectFill
        avatar.clipsToBounds = true
        avatar.layer.cornerRadius = PostStyle.avatarSize / 2
        avatar.backgroundColor = UIColor(white: 0.92, alpha: 1)
        avatar.translatesAutoresizingMaskIntoConstraints = false

        headerLabel.numberOfLines = 1
        headerLabel.lineBreakMode = .byTruncatingTail
        headerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let ellipsis = UIImageView(image: UIImage(systemName: "ellipsis",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)))
        ellipsis.tintColor = PostStyle.text
        ellipsis.setContentHuggingPriority(.required, for: .horizontal)
        let headerRow = UIStackView(arrangedSubviews: [headerLabel, ellipsis])
        headerRow.spacing = 8
        headerRow.alignment = .center

        bodyLabel.numberOfLines = 0

        var actionViews: [UIView] = []
        for symbol in PostStyle.actionSymbols {
            let icon = UIImageView(image: UIImage(systemName: symbol,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: PostStyle.iconSize)))
            icon.tintColor = PostStyle.text
            let label = UILabel()
            countLabels.append(label)
            let pair = UIStackView(arrangedSubviews: [icon, label])
            pair.spacing = PostStyle.actionInnerSpacing
            pair.alignment = .center
            actionViews.append(pair)
        }
        let actions = UIStackView(arrangedSubviews: actionViews + [UIView()])
        actions.spacing = PostStyle.actionSpacing
        actions.alignment = .center

        let column = UIStackView(arrangedSubviews: [headerRow, bodyLabel, mediaView, videoView, shelfView, reactionsView, actions])
        column.axis = .vertical
        column.spacing = PostStyle.columnSpacing
        column.alignment = .fill
        column.translatesAutoresizingMaskIntoConstraints = false

        let hairline = UIView()
        hairline.backgroundColor = PostStyle.hairline
        hairline.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(avatar)
        contentView.addSubview(column)
        contentView.addSubview(hairline)
        let inset = PostStyle.sideInset
        NSLayoutConstraint.activate([
            avatar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: inset),
            avatar.topAnchor.constraint(equalTo: contentView.topAnchor, constant: PostStyle.verticalInset),
            avatar.widthAnchor.constraint(equalToConstant: PostStyle.avatarSize),
            avatar.heightAnchor.constraint(equalToConstant: PostStyle.avatarSize),
            column.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: PostStyle.gutter),
            column.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -inset),
            column.topAnchor.constraint(equalTo: contentView.topAnchor, constant: PostStyle.verticalInset),
            column.bottomAnchor.constraint(equalTo: hairline.topAnchor, constant: -PostStyle.verticalInset),
            avatar.bottomAnchor.constraint(lessThanOrEqualTo: hairline.topAnchor, constant: -PostStyle.verticalInset),
            hairline.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            hairline.heightAnchor.constraint(equalToConstant: PostStyle.hairlineHeight),
            videoView.heightAnchor.constraint(equalTo: videoView.widthAnchor,
                                              multiplier: 1 / PostVideoLibrary.aspectRatio).withPriority(.required - 1),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        loads.forEach { $0.cancel() }
        loads.removeAll()
        avatar.image = nil
        mediaView.clearImages()
        videoView.poster.image = nil
        stopVideo()
    }

    func startVideo() {
        shelfView.setOnScreen(true)
        guard let video, videoView.player == nil else { return }
        videoView.player = PostLoopingPlayer(url: video.url)
    }

    func stopVideo() {
        shelfView.setOnScreen(false)
        videoView.player?.stop()
        videoView.player = nil
    }

    func configure(post: PostItem, imageSource: any ImageSource) {
        postID = post.id
        headerLabel.attributedText = PostStyle.headerAttributed(post)
        bodyLabel.attributedText = PostStyle.bodyAttributed(post)
        for (label, count) in zip(countLabels, PostStyle.actionCounts(post)) {
            label.attributedText = count > 0 ? PostStyle.countAttributed(count) : nil
            label.isHidden = count == 0
        }

        mediaView.isHidden = post.media.isEmpty
        mediaView.setCount(post.media.count, aspect: PostMediaGrid.boxAspect(post.media))
        mediaAspect?.isActive = false
        if !post.media.isEmpty {
            mediaAspect = mediaView.heightAnchor.constraint(
                equalTo: mediaView.widthAnchor, multiplier: 1 / PostMediaGrid.boxAspect(post.media))
            mediaAspect?.priority = .required - 1
            mediaAspect?.isActive = true
        }

        shelfView.isHidden = post.shelf.isEmpty
        shelfView.configure(cards: post.shelf, imageSource: imageSource)
        reactionsView.isHidden = post.reactions.isEmpty
        reactionsView.configure(post.reactions)

        video = post.video
        videoView.isHidden = post.video == nil
        if let video = post.video { load(video.posterURL, into: videoView.poster, imageSource: imageSource) }

        load(post.avatarURL, into: avatar, imageSource: imageSource)
        for (i, m) in post.media.enumerated() {
            load(m.url, into: mediaView.imageViews[i], imageSource: imageSource)
        }
    }

    private func load(_ url: URL, into view: UIImageView, imageSource: any ImageSource) {
        let id = postID
        loads.append(Task { @MainActor [weak self, weak view] in
            let image = await UIKitPostImage.load(url, imageSource: imageSource)
            guard !Task.isCancelled, let self, self.postID == id else { return }
            view?.image = image
        })
    }
}

/// Up to four rounded image views placed by `PostMediaGrid.frames`.
private final class PostMediaGridView: UIView {
    let imageViews: [UIImageView] = (0..<4).map { _ in
        let v = UIImageView()
        v.contentMode = .scaleAspectFill
        v.clipsToBounds = true
        v.layer.cornerRadius = PostStyle.mediaCorner
        v.backgroundColor = UIColor(white: 0.92, alpha: 1)
        return v
    }
    private var count = 0
    private var aspect: CGFloat = 1

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageViews.forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setCount(_ count: Int, aspect: CGFloat) {
        self.count = count
        self.aspect = aspect
        for (i, v) in imageViews.enumerated() { v.isHidden = i >= count }
        setNeedsLayout()
    }

    func clearImages() { imageViews.forEach { $0.image = nil } }

    override func layoutSubviews() {
        super.layoutSubviews()
        for (v, f) in zip(imageViews, PostMediaGrid.frames(count: count, width: bounds.width, aspect: aspect)) {
            v.frame = f
        }
    }
}

/// Poster image with an AVPlayerLayer on top, rounded like the photos.
final class PostVideoView: UIView {
    let poster = UIImageView()
    private let playerView = PostPlayerLayerView()
    var player: PostLoopingPlayer? {
        didSet { playerView.playerLayer.player = player?.player }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        layer.cornerRadius = PostStyle.mediaCorner
        backgroundColor = UIColor(white: 0.92, alpha: 1)
        poster.contentMode = .scaleAspectFill
        for v in [poster, playerView] as [UIView] {
            v.frame = bounds
            v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(v)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

private extension NSLayoutConstraint {
    func withPriority(_ p: UILayoutPriority) -> NSLayoutConstraint {
        priority = p
        return self
    }
}
