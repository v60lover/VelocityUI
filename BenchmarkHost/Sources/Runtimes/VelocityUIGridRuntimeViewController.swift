// VelocityUIGridRuntimeViewController.swift

import SwiftUI
import UIKit
@_spi(Diagnostics) import VelocityUI

/// Live-only demo VC for `.grid(columns:spacing:)` (VelocityUI-0c5 grid DSL). Sibling of
/// `VelocityUIRuntimeViewController`, not a modification of it — this screen exists purely so the
/// picker has somewhere to open a scrollable grid; it isn't part of the headless runtime matrix
/// (no `LaunchArguments.Runtime` case, no orchestrator param) since the ask was "open it and
/// scroll it", not a measured comparison against the other runtimes.
@MainActor
final class VelocityUIGridRuntimeViewController: UIViewController {
    private let benchmarkItems: [BenchmarkItem]
    private let harness: BenchmarkHarness
    private let environment: RenderEnvironment
    private let variableHeight: Bool
    private let promos: Bool
    private var liveMetrics: LiveMetricsController?

    /// `variableHeight`: tiles use the item's real aspect ratio plus a 1-4 line caption, so rows
    /// differ in height and exercise row-aware frame refinement (VelocityUI-2uk3).
    /// `promos`: about 1 tile in 11 becomes a full-width 3x1 promo at a scattered position, laid
    /// out by the span grid (`.gridSpan`); a promo that does not fit waits for its row to fill.
    init(items: [BenchmarkItem], harness: BenchmarkHarness, variableHeight: Bool = false, promos: Bool = false) {
        self.benchmarkItems = items
        self.variableHeight = variableHeight
        self.promos = promos
        self.harness = harness
        self.environment = RenderEnvironment(diagnostics: RenderDiagnostics(
            contentDelivery: { kind in
                switch kind {
                case .fromGrayPlaceholder:
                    harness.recordGrayToImageTransition()
                case .fromThumbnailPlaceholder:
                    harness.recordThumbnailToImageTransition()
                }
            },
            pipelineTaskSpawn: {
                harness.recordPipelineTaskSpawn()
            }
        ))
        super.init(nibName: nil, bundle: nil)
        title = promos ? "Grid — promos" : variableHeight ? "Grid — variable height" : "VelocityUI — Grid"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let feedView = VelocityUIGridFeedView(
            items: benchmarkItems, environment: environment, variableHeight: variableHeight, promos: promos)
        let hostVC = UIHostingController(rootView: feedView)
        addChild(hostVC)
        hostVC.view.frame = view.bounds
        hostVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hostVC.view)
        hostVC.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard let scrollView = view.firstScrollView, liveMetrics == nil else { return }
        let c = LiveMetricsController(scrollView: scrollView, harness: harness, imageMode: LaunchArguments().imageMode, runtimeLabel: promos ? "VelocityUI-grid-promo" : variableHeight ? "VelocityUI-grid-varh" : "VelocityUI-grid")
        c.start()
        liveMetrics = c
    }
}

// MARK: - SwiftUI feed view

private struct VelocityUIGridFeedView: View {
    let items: [BenchmarkItem]
    let environment: RenderEnvironment
    let variableHeight: Bool
    let promos: Bool

    var body: some View {
        let feed = AsyncFeed(items: items, environment: environment, layout: .grid(columns: 3, spacing: 6)) { item in
            VelocityUIGridBenchmarkCell(item: item, variableHeight: variableHeight, isPromo: promos && Self.isPromo(item))
        }
        .prefetchScreens(leading: 2, trailing: 1)
        if promos {
            feed.gridSpan { Self.isPromo($0) ? GridSpan(columns: 3) : .one }
        } else {
            feed
        }
    }

    /// Deterministic but scattered, so promos land at every column offset.
    static func isPromo(_ item: BenchmarkItem) -> Bool {
        (item.id &* 2_654_435_761) % 11 == 0
    }
}

// MARK: - Cell DSL

/// Square tile — `.grid`'s row height comes from the tallest cell in the row (see
/// `GridLayoutProvider`), so a fixed `aspectRatio: 1` regardless of the item's real
/// `aspectRatio` keeps every row a uniform height, the look people expect from a grid.
private struct VelocityUIGridBenchmarkCell: RenderView {
    let item: BenchmarkItem
    let variableHeight: Bool
    var isPromo = false

    var renderBody: VStackNode {
        VStackNode(alignment: .leading, spacing: 4) {
            AsyncImageNode(url: item.imageURL, aspectRatio: isPromo ? 3 : variableHeight ? CGFloat(item.aspectRatio) : 1, contentMode: .fill)
                .cornerRadius(4)
                .placeholder(thumbnail: item.thumbnailData)
                .placeholder(blurHash: item.blurHash)
            if variableHeight {
                TextNode(Self.caption(for: item.id), font: VFontDescriptor(size: 12, weight: VFontDescriptor.regularWeight))
            }
        }
    }

    /// Deterministic 1-4 line caption so neighbouring tiles in a row differ in height.
    private static func caption(for id: Int) -> String {
        let words = ["tile", "row", "grid", "height", "caption", "refine", "layout", "frame"]
        let count = 2 + (id * 7) % 4 * 5
        return "#\(id) " + (0..<count).map { words[($0 + id) % words.count] }.joined(separator: " ")
    }
}
