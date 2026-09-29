// RuntimePickerViewController.swift

import UIKit

final class RuntimePickerViewController: UITableViewController {
    private let items: [BenchmarkItem]
    private let imageSource: any ImageSource
    private let harness: BenchmarkHarness

    private let runtimes: [(title: String, runtime: LaunchArguments.Runtime)] = [
        ("VelocityUI AsyncFeed", .velocityUI),
        ("SwiftUI LazyVStack", .swiftUILazyVStack),
        ("SwiftUI List", .swiftUIList),
        ("UICollectionView", .uiCollectionView),
        ("Texture ASCollectionNode", .texture),
    ]

    /// VelocityUI-xxf7's `stream` scenario isn't a `LaunchArguments.Runtime` — it's VelocityUI-only
    /// and isn't driven by scrolling, so it doesn't belong in `runtimes` above (which
    /// `makeRuntimeVC` treats generically across every library) or in `AppDelegate.makeRuntimeVC`'s
    /// switch. It gets its own table section instead, pushing `StreamBenchmarkViewController`
    /// directly.
    private static let streamSectionTitle = "Scenarios"
    private static let streamRowTitle = "VelocityUI — Streaming Text"
    /// VelocityUI-0tbi: a second "Scenarios" row so the user can flip gesture-gated deferral
    /// ON/OFF in one on-device session (dragging under each) without relaunching the app.
    private static let streamDeferralRowTitle = "VelocityUI — Streaming Text (gesture-gated deferral)"
    /// VelocityUI-25q7: a third row — same transcript UI as the two rows above, but the assistant
    /// side streams from a real OpenAI-compatible endpoint (`LiveLLMClient`) instead of a canned
    /// token list, and the user drives it by typing (`LiveLLMViewController`'s input bar) rather
    /// than the scenario auto-playing scripted turns.
    private static let liveLLMRowTitle = "VelocityUI — Live LLM"
    /// `StreamStressDataset` rows, split into text-only and code-only so a memory spike or scroll
    /// lag can be pinned to one block kind without scrolling the transcript.
    private static let largeStressTextRowTitle = "VelocityUI — Streaming Text (large stress — text)"
    private static let largeStressCodeRowTitle = "VelocityUI — Streaming Text (large stress — code)"
    private static let fullStressVelocityRowTitle = "VelocityUI — Full stream stress"
    private static let fullStressRillRowTitle = "Rill — Full stream stress"
    private static let swiftStreamingMarkdownRowTitle = "SwiftStreamingMarkdown — Full stream stress"
    private static let markdownDisplayViewRowTitle = "MarkdownDisplayView — Full stream stress"
    private static let stxMarkdownViewRowTitle = "STXMarkdownView — Full stream stress"
    private static let streamRowCount = 10
    private static let streamRowSubtitles = [
        "Canned transcript, auto-plays",
        "Same, with scroll-gated update deferral",
        "Real network reply, you type the prompt",
        "Huge paragraphs + inline markup, no code",
        "One 3000-line code fence",
        "All StreamStressDataset turns, 40 tokens/s by default",
        "Same turns and token cadence as VelocityUI",
        "Same turns and cadence, SwiftUI snapshots",
        "Same turns and cadence, UIKit + TextKit 2",
        "Same turns and cadence, UIKit + TextKit 1",
    ]
    private static let streamRowIcons = ["text.append", "hand.draw", "bolt.fill", "chart.bar.doc.horizontal", "curlybraces", "text.book.closed", "text.book.closed", "text.book.closed", "text.book.closed", "text.book.closed"]

    /// VelocityUI-0c5's `.grid(columns:spacing:)` DSL — same shape as the `Scenarios` section
    /// above (live-only, not part of the `runtimes` matrix `makeRuntimeVC` drives generically):
    /// there's no headless/measured path for it yet, just "open it, scroll it".
    private static let gridSectionTitle = "Grid"
    private static let gridRowTitle = "VelocityUI — Grid"

    init(items: [BenchmarkItem], imageSource: any ImageSource, harness: BenchmarkHarness) {
        self.items = items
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
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 3 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return runtimes.count
        case 1: return Self.streamRowCount
        default: return 1
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return nil
        case 1: return Self.streamSectionTitle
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
        case 1:
            let row = indexPath.row
            content.text = [
                Self.streamRowTitle, Self.streamDeferralRowTitle, Self.liveLLMRowTitle,
                Self.largeStressTextRowTitle, Self.largeStressCodeRowTitle,
                Self.fullStressVelocityRowTitle, Self.fullStressRillRowTitle,
                Self.swiftStreamingMarkdownRowTitle, Self.markdownDisplayViewRowTitle,
                Self.stxMarkdownViewRowTitle,
            ][row]
            content.secondaryText = Self.streamRowSubtitles[row]
            content.image = UIImage(systemName: Self.streamRowIcons[row])
        default:
            content.text = Self.gridRowTitle
            content.secondaryText = "Masonry-style grid, live-only"
            content.image = UIImage(systemName: "square.grid.2x2")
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
        case 1 where indexPath.row == 2:
            let vc = LiveLLMViewController()
            navigationController?.pushViewController(vc, animated: true)
        case 1 where indexPath.row >= 6:
            let backends: [() -> any MarkdownStreamBackend] = [
                { RillStreamBackend() },
                { SwiftStreamingMarkdownBackend() },
                { MarkdownDisplayViewBackend() },
                { STXMarkdownViewBackend() },
            ]
            let vc = MarkdownStreamBenchmarkViewController(
                harness: harness,
                backend: backends[indexPath.row - 6](),
                turns: StreamStressDataset.turns(),
                tokensPerSecond: LaunchArguments().streamTokensPerSecond
            )
            navigationController?.pushViewController(vc, animated: true)
        case 1:
            // VelocityUI-0tbi: hot-rasterize/rate/text-only now read from LaunchArguments (were
            // hardcoded before this bead) — without this, configs C (--hot-rasterize off) and D
            // (--stream-rate 5) from the bead's measurement protocol had no manual/on-device path
            // at all, since the headless matrix can't drive a real gesture for this scenario.
            let args = LaunchArguments()
            let vc = StreamBenchmarkViewController(
                harness: harness,
                orchestrator: nil,
                hotBlockRasterizeEnabled: args.hotBlockRasterizeMode == .on,
                gestureGatedDeferralEnabled: indexPath.row == 1,
                includeInterleavedBlocks: indexPath.row == 5 ? false : !args.streamTextOnly,
                turns: indexPath.row == 3 ? StreamStressDataset.textTurns()
                    : indexPath.row == 4 ? StreamStressDataset.codeTurns()
                    : indexPath.row == 5 ? StreamStressDataset.turns() : StreamDataset.turns(),
                tokensPerSecond: args.streamTokensPerSecond
            )
            if indexPath.row == 5 { vc.title = Self.fullStressVelocityRowTitle }
            navigationController?.pushViewController(vc, animated: true)
        default:
            let vc = VelocityUIGridRuntimeViewController(items: items, harness: harness)
            navigationController?.pushViewController(vc, animated: true)
        }
    }

    private func makeRuntimeVC(runtime: LaunchArguments.Runtime) -> UIViewController {
        switch runtime {
        case .velocityUI:        return VelocityUIRuntimeViewController(items: items, imageSource: imageSource, harness: harness)
        case .swiftUILazyVStack: return SwiftUILazyVStackRuntimeViewController(items: items, imageSource: imageSource, harness: harness)
        case .swiftUIList:       return SwiftUIListRuntimeViewController(items: items, imageSource: imageSource, harness: harness)
        case .uiCollectionView:  return UICollectionViewRuntimeViewController(items: items, imageSource: imageSource, harness: harness)
        case .texture:           return TextureRuntimeViewController(items: items, imageSource: imageSource, harness: harness)
        }
    }
}
