// RuntimePickerViewController.swift

import UIKit

final class RuntimePickerViewController: UITableViewController {
    private let mixedItems: [BenchmarkItem]
    private let squareItems: [BenchmarkItem]
    /// Toggled from the nav bar: all photos 1:1 (a typical uniform feed) vs mixed 1:2…2:1 ratios.
    private var squarePhotos = false
    /// Toggled from the nav bar: the runtime rows open the light feed or the heavy post feed.
    private var cellKind = LaunchArguments.CellKind.light
    private lazy var posts = PostDataset.generate(count: mixedItems.count)
    private lazy var heavyPosts = PostDataset.generate(count: mixedItems.count, heavy: true)
    private var items: [BenchmarkItem] { squarePhotos ? squareItems : mixedItems }
    private let imageSource: any ImageSource
    private let harness: BenchmarkHarness

    private let runtimes: [(title: String, runtime: LaunchArguments.Runtime)] = [
        ("VelocityUI AsyncFeed", .velocityUI),
        ("SwiftUI LazyVStack", .swiftUILazyVStack),
        ("SwiftUI List", .swiftUIList),
        ("UICollectionView", .uiCollectionView),
        ("Texture ASCollectionNode", .texture),
    ]

    /// VelocityUI-0c5's `.grid(columns:spacing:)` DSL — live-only, not part of the `runtimes`
    /// matrix `makeRuntimeVC` drives generically:
    /// there's no headless/measured path for it yet, just "open it, scroll it".
    private static let gridSectionTitle = "Grid"
    private static let gridRowTitle = "VelocityUI — Grid"
    private static let shelvesRowTitle = "VelocityUI — Shelves"

    init(items: [BenchmarkItem], imageSource: any ImageSource, harness: BenchmarkHarness) {
        self.mixedItems = items
        self.squareItems = BenchmarkDataset.generate(count: items.count, uniformAspectRatio: 1)
        self.imageSource = imageSource
        self.harness = harness
        super.init(style: .insetGrouped)
        title = "BenchmarkHost"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 60
        navigationController?.navigationBar.prefersLargeTitles = true
        updatePhotoModeButton()
        updateCellKindButton()
    }

    private func updateCellKindButton() {
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "Cell: \(cellKind.rawValue)", style: .plain,
            target: self, action: #selector(toggleCellKind))
    }

    @objc private func toggleCellKind() {
        switch cellKind {
        case .light: cellKind = .post
        case .post: cellKind = .heavy
        case .heavy: cellKind = .light
        }
        updateCellKindButton()
    }

    private func updatePhotoModeButton() {
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: squarePhotos ? "Photos: 1:1" : "Photos: mixed", style: .plain,
            target: self, action: #selector(togglePhotoMode))
    }

    @objc private func togglePhotoMode() {
        squarePhotos.toggle()
        updatePhotoModeButton()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 2 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return runtimes.count
        default: return 14
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return nil
        default: return Self.gridSectionTitle
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        var content = UIListContentConfiguration.subtitleCell()
        content.textProperties.font = .preferredFont(forTextStyle: .headline)
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
        content.secondaryTextProperties.color = .secondaryLabel
        content.imageProperties.tintColor = .systemBlue

        switch indexPath.section {
        case 0:
            content.text = runtimes[indexPath.row].title
            content.secondaryText = "Scroll benchmark"
            content.image = UIImage(systemName: "square.stack.3d.up")
        default:
            if indexPath.row == 13 {
                content.text = "VelocityUI — Hosted views"
                content.secondaryText = "Maps, a web page, a SwiftUI sheet and map cards in a shelf (HostingNode)"
                content.image = UIImage(systemName: "map")
                break
            }
            if indexPath.row == 12 {
                content.text = "VelocityUI — Warm Up"
                content.secondaryText = "Warm the feed here, open it on tap: first frame with media, no placeholders"
                content.image = UIImage(systemName: "flame")
                break
            }
            if indexPath.row == 11 {
                content.text = "VelocityUI — Live layers"
                content.secondaryText = "Heart burst on like (play once) and looping spinners (LiveLayerNode)"
                content.image = UIImage(systemName: "heart")
                break
            }
            if indexPath.row == 10 {
                content.text = "VelocityUI — Tags and LIVE badge"
                content.secondaryText = "Wrapping tag chips (FlowStack) and a LIVE badge over videos (overlay)"
                content.image = UIImage(systemName: "tag")
                break
            }
            if indexPath.row == 9 {
                content.text = "VelocityUI — Grid with tall videos"
                content.secondaryText = "1x3 vertical videos alternating left and right (fixed row height)"
                content.image = UIImage(systemName: "rectangle.portrait.split.2x1")
                break
            }
            if indexPath.row == 8 {
                content.text = "VelocityUI — Grid with promos"
                content.secondaryText = "Full-width 3x1 promo tiles at scattered positions (span grid)"
                content.image = UIImage(systemName: "rectangle.grid.1x2")
                break
            }
            if indexPath.row >= 6 {
                let grid = indexPath.row == 6
                content.text = grid ? "VelocityUI — GIF grid" : "VelocityUI — GIF feed"
                content.secondaryText = grid
                    ? "3 columns of animated GIFs; GIF memory and decode HUD"
                    : "GIF rows between photo rows; GIF memory and decode HUD"
                content.image = UIImage(systemName: grid ? "square.grid.3x3" : "photo.stack")
                break
            }
            if indexPath.row == 5 {
                content.text = "Texture — Video feed"
                content.secondaryText = "Same grid on ASCollectionNode: ASVideoNode, ASImageNode GIFs"
                content.image = UIImage(systemName: "play.square.stack.fill")
                break
            }
            if indexPath.row == 4 {
                content.text = "VelocityUI — Video feed"
                content.secondaryText = "3-column grid: photos, videos and GIFs together"
                content.image = UIImage(systemName: "play.square.stack")
                break
            }
            if indexPath.row == 3 {
                content.text = "Video spike"
                content.secondaryText = "ns55.1 on-device checks: audio, decoders, first frame, corners, loop"
                content.image = UIImage(systemName: "play.rectangle")
                break
            }
            if indexPath.row == 2 {
                content.text = Self.shelvesRowTitle
                content.secondaryText = "Horizontal shelves between rows, live-only"
                content.image = UIImage(systemName: "rectangle.split.3x1")
                break
            }
            let varh = indexPath.row == 1
            content.text = varh ? "VelocityUI — Grid (variable height)" : Self.gridRowTitle
            content.secondaryText = varh ? "Real aspect ratios + 1-4 line captions" : "Square tiles, live-only"
            content.image = UIImage(systemName: varh ? "rectangle.grid.3x2" : "square.grid.2x2")
        }
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch indexPath.section {
        case 0:
            let runtime = runtimes[indexPath.row].runtime
            let vc = makeRuntimeVC(runtime: runtime)
            navigationController?.pushViewController(vc, animated: true)
        default:
            if indexPath.row == 13 {
                navigationController?.pushViewController(VelocityUIHostedViewsRuntimeViewController(), animated: true)
                return
            }
            if indexPath.row == 12 {
                navigationController?.pushViewController(VelocityUIWarmUpRuntimeViewController(items: items), animated: true)
                return
            }
            if indexPath.row == 11 {
                navigationController?.pushViewController(
                    VelocityUILiveLayersRuntimeViewController(items: items, harness: harness), animated: true)
                return
            }
            if indexPath.row == 10 {
                navigationController?.pushViewController(
                    VelocityUITagCardsRuntimeViewController(items: items, harness: harness), animated: true)
                return
            }
            if indexPath.row == 9 {
                navigationController?.pushViewController(
                    VelocityUITallVideoGridRuntimeViewController(items: items, harness: harness), animated: true)
                return
            }
            if indexPath.row == 8 {
                navigationController?.pushViewController(
                    VelocityUIGridRuntimeViewController(items: items, harness: harness, promos: true), animated: true)
                return
            }
            if indexPath.row >= 6 {
                let mode: VelocityUIGIFRuntimeViewController.Mode = indexPath.row == 6 ? .grid : .feed
                navigationController?.pushViewController(
                    VelocityUIGIFRuntimeViewController(mode: mode, items: items, harness: harness), animated: true)
                return
            }
            if indexPath.row == 5 {
                navigationController?.pushViewController(
                    TextureVideoFeedRuntimeViewController(items: items, harness: harness), animated: true)
                return
            }
            if indexPath.row == 4 {
                navigationController?.pushViewController(
                    VelocityUIVideoFeedRuntimeViewController(items: items, harness: harness), animated: true)
                return
            }
            if indexPath.row == 3 {
                navigationController?.pushViewController(VideoSpikeViewController(), animated: true)
                return
            }
            if indexPath.row == 2 {
                navigationController?.pushViewController(
                    VelocityUIShelvesRuntimeViewController(items: items, harness: harness), animated: true)
                return
            }
            let vc = VelocityUIGridRuntimeViewController(items: items, harness: harness, variableHeight: indexPath.row == 1)
            navigationController?.pushViewController(vc, animated: true)
        }
    }

    private func makeRuntimeVC(runtime: LaunchArguments.Runtime) -> UIViewController {
        if cellKind != .light {
            return PostFeedFactory.make(runtime: runtime, posts: cellKind == .heavy ? heavyPosts : posts,
                                        imageSource: imageSource, harness: harness)
        }
        switch runtime {
        case .velocityUI:        return VelocityUIRuntimeViewController(items: items, imageSource: imageSource, harness: harness)
        case .swiftUILazyVStack: return SwiftUILazyVStackRuntimeViewController(items: items, imageSource: imageSource, harness: harness)
        case .swiftUIList:       return SwiftUIListRuntimeViewController(items: items, imageSource: imageSource, harness: harness)
        case .uiCollectionView:  return UICollectionViewRuntimeViewController(items: items, imageSource: imageSource, harness: harness)
        case .texture:           return TextureRuntimeViewController(items: items, imageSource: imageSource, harness: harness)
        }
    }
}
