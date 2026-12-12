// VelocityUIGIFRuntimeViewController.swift

import SwiftUI
import UIKit
@_spi(Diagnostics) import VelocityUI

/// Live GIF benchmark (VelocityUI-z3fn.7): a 3-column grid of GIF tiles, or a vertical feed of GIF
/// rows between photo rows. The standard HUD shows fps, frame times and hitches; a second panel
/// shows the GIF pipeline: resident frame bytes against the feed ceiling, players, fetches, decodes.
@MainActor
final class VelocityUIGIFRuntimeViewController: UIViewController {
    enum Mode { case grid, feed }

    private let mode: Mode
    private let items: [BenchmarkItem]
    private let harness: BenchmarkHarness
    private let environment = RenderEnvironment()
    private var liveMetrics: LiveMetricsController?
    private let statsLabel = UILabel()
    private var statsTimer: Timer?
    private var peakResident = 0

    init(mode: Mode, items: [BenchmarkItem], harness: BenchmarkHarness) {
        self.mode = mode
        self.items = items
        self.harness = harness
        super.init(nibName: nil, bundle: nil)
        title = mode == .grid ? "VelocityUI — GIF grid" : "VelocityUI — GIF feed"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        statsLabel.numberOfLines = 0
        statsLabel.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        statsLabel.textColor = .white
        statsLabel.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        statsLabel.text = " generating GIFs… "
        statsLabel.translatesAutoresizingMaskIntoConstraints = false
        Task { [weak self] in
            let urls = await Task.detached(priority: .userInitiated) { try? GIFFixtureFactory.urls() }.value
            guard let self, let urls else {
                self?.statsLabel.text = " GIF generation failed "
                return
            }
            self.mountFeed(urls: urls)
        }
        view.addSubview(statsLabel)
        NSLayoutConstraint.activate([
            statsLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            statsLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
        ])
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        statsTimer?.invalidate()
        statsTimer = nil
        liveMetrics?.stop()
        liveMetrics = nil
    }

    private func mountFeed(urls: [URL]) {
        let rows = GIFBenchRow.make(mode: mode, items: items, gifs: urls)
        let host = UIHostingController(rootView: GIFBenchFeedView(rows: rows, mode: mode, environment: environment))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(host.view, belowSubview: statsLabel)
        host.didMove(toParent: self)
        DispatchQueue.main.async { [weak self] in self?.startMetrics() }
    }

    private func startMetrics() {
        if liveMetrics == nil, let scrollView = view.firstScrollView {
            let c = LiveMetricsController(
                scrollView: scrollView, harness: harness, imageMode: LaunchArguments().imageMode,
                runtimeLabel: mode == .grid ? "VelocityUI-gif-grid" : "VelocityUI-gif-feed")
            c.start()
            liveMetrics = c
        }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshStats() }
        }
        RunLoop.main.add(timer, forMode: .common)
        statsTimer = timer
    }

    private func refreshStats() {
        let actor = environment.gifActor
        Task { [weak self] in
            let s = await actor.stats()
            guard let self else { return }
            self.peakResident = max(self.peakResident, s.residentBytes)
            let mb = { (b: Int) in String(format: "%.1f", Double(b) / 1_048_576) }
            self.statsLabel.text = " GIF resident \(mb(s.residentBytes)) MB · peak \(mb(self.peakResident)) MB"
                + " / ceiling \(mb(s.budget.feedCeilingBytes)) MB \n"
                + " players \(s.playerCount) · fetches \(s.fetchCount) · decodes \(s.decodeCount)"
                + " · warnings \(s.memoryWarningCount) "
        }
    }
}

// MARK: - Data

/// A GIF tile/row or, in feed mode, a photo row between them.
enum GIFBenchRow: Identifiable, Sendable, Equatable {
    case gif(id: Int, url: URL, aspectRatio: CGFloat)
    case photo(BenchmarkItem)

    var id: Int {
        switch self {
        case .gif(let id, _, _): return 1_000_000 + id
        case .photo(let item): return item.id
        }
    }

    static let columns = 3
    static let gridTiles = 300

    /// Grid: 300 square GIF tiles cycling the fixture set. Feed: 2 GIF rows then a photo row,
    /// GIFs alternating 1:1 and 4:3.
    static func make(mode: VelocityUIGIFRuntimeViewController.Mode, items: [BenchmarkItem], gifs: [URL]) -> [GIFBenchRow] {
        switch mode {
        case .grid:
            return (0..<gridTiles).map { .gif(id: $0, url: gifs[$0 % gifs.count], aspectRatio: 1) }
        case .feed:
            var rows: [GIFBenchRow] = []
            var gif = 0
            for item in items {
                for _ in 0..<2 {
                    rows.append(.gif(id: gif, url: gifs[gif % gifs.count], aspectRatio: gif % 2 == 0 ? 1 : 4.0 / 3))
                    gif += 1
                }
                rows.append(.photo(item))
            }
            return rows
        }
    }
}

// MARK: - SwiftUI feed view

private struct GIFBenchFeedView: View {
    let rows: [GIFBenchRow]
    let mode: VelocityUIGIFRuntimeViewController.Mode
    let environment: RenderEnvironment

    var body: some View {
        if mode == .grid {
            AsyncFeed(items: rows, environment: environment, layout: .grid(columns: GIFBenchRow.columns, spacing: 2)) { row in
                GIFBenchCell(row: row, caption: false)
            }
        } else {
            AsyncFeed(items: rows, environment: environment) { row in
                GIFBenchCell(row: row, caption: true)
            }
        }
    }
}

// MARK: - Cell DSL

private struct GIFBenchCell: RenderView {
    let row: GIFBenchRow
    let caption: Bool

    var renderBody: VStackNode {
        VStackNode(alignment: .leading, spacing: 6) {
            if case .gif(let id, let url, let ratio) = row {
                AsyncGIFNode(url: url, aspectRatio: ratio, contentMode: .fill, cornerRadius: caption ? 12 : 0)
                if caption {
                    TextNode("GIF \(id) · \(GIFFixtureFactory.frames) frames", font: .body).lineLimit(1)
                }
            }
            if case .photo(let item) = row {
                AsyncImageNode(url: item.imageURL, aspectRatio: CGFloat(item.aspectRatio), contentMode: .fill)
                    .cornerRadius(CGFloat(item.cornerRadius))
                    .placeholder(thumbnail: item.thumbnailData)
                    .placeholder(blurHash: item.blurHash)
                TextNode(item.caption, font: .body).lineLimit(2)
            }
        }
    }
}
