// VelocityUIRuntimeViewController.swift

import SwiftUI
import UIKit
@_spi(Diagnostics) import VelocityUI

@MainActor
final class VelocityUIRuntimeViewController: UIViewController {
    private let benchmarkItems: [BenchmarkItem]
    private let imageSource: any ImageSource
    private let harness: BenchmarkHarness
    private let orchestrator: BenchmarkOrchestrator?
    private let environment: RenderEnvironment
    private var liveMetrics: LiveMetricsController?

    init(items: [BenchmarkItem], imageSource: any ImageSource, harness: BenchmarkHarness, orchestrator: BenchmarkOrchestrator? = nil) {
        self.benchmarkItems = items
        self.imageSource = imageSource
        self.harness = harness
        self.orchestrator = orchestrator
        // `harness` (the init parameter, not `self.harness`) is captured here — `self` isn't
        // fully initialized until after `super.init()` below, so it can't be referenced yet.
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
        title = "VelocityUI"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let feedView = VelocityUIFeedView(items: benchmarkItems, environment: environment) { [weak self] text in
            self?.showTapToast(text)
        }
        let hostVC = UIHostingController(rootView: feedView)
        addChild(hostVC)
        hostVC.view.frame = view.bounds
        hostVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hostVC.view)
        hostVC.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard let scrollView = view.firstScrollView else { return }
        orchestrator?.scrollViewReady(scrollView)
        if orchestrator == nil, liveMetrics == nil {
            let c = LiveMetricsController(scrollView: scrollView, harness: harness, imageMode: LaunchArguments().imageMode, runtimeLabel: "VelocityUI")
            c.start()
            liveMetrics = c
        }
    }
}

// MARK: - SwiftUI feed view

private struct VelocityUIFeedView: View {
    @State private var items: [BenchmarkItem]
    @State private var refreshCount = 0
    @State private var tapDeletes = false
    let environment: RenderEnvironment
    let toast: @MainActor (String) -> Void

    init(items: [BenchmarkItem], environment: RenderEnvironment, toast: @escaping @MainActor (String) -> Void) {
        _items = State(initialValue: items)
        self.environment = environment
        self.toast = toast
    }

    /// Simulates a network reload: waits a second, then puts three "new" posts on top, reusing
    /// existing images under fresh negative ids.
    private func refresh() async {
        try? await Task.sleep(for: .seconds(1))
        prependThree()
        toast("refresh: +3 posts on top")
    }

    private func prependThree() {
        refreshCount += 1
        let base = -refreshCount * 10
        let fresh = items.prefix(3).enumerated().map { offset, item in
            BenchmarkItem(id: base - offset, imageURL: item.imageURL, aspectRatio: item.aspectRatio,
                          cornerRadius: item.cornerRadius, caption: "New post \(refreshCount).\(offset + 1)",
                          thumbnailData: item.thumbnailData, blurHash: item.blurHash)
        }
        items = fresh + items
    }

    var body: some View {
        AsyncFeed(items: items, environment: environment) { item in
            VelocityUIBenchmarkCell(item: item)
        }
        .onTap { item, _ in
            if tapDeletes {
                items.removeAll { $0.id == item.id }
            } else {
                toast("tap: row \(item.id)")
            }
        }
        .onNodeTap { item, action, _ in
            if action == ActionID("expand"), let i = items.firstIndex(where: { $0.id == item.id }) {
                items[i].isExpanded = true
            }
            toast("tap: row \(item.id) (action \(action.rawValue))")
        }
        .onDoubleTap { item, _ in toast("double tap: row \(item.id)") }
        .onLinkTap { item, url, _ in toast("link: row \(item.id) \(url.absoluteString)") }
        .onLongPress { item, target, frame in
            toast("long press: row \(item.id) \(target) at \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))")
        }
        .onRefresh { await refresh() }
        .prefetchWindow(ahead: 10, behind: 5)
        // Under a large-title nav bar the feed must sit beneath the bar, like List does, or the
        // bar and the feed disagree about where the refresh spinner goes and it flickers.
        .ignoresSafeArea()
        // Inserts above whatever is on screen, to check the visible posts stay put.
        .overlay(alignment: .bottomTrailing) {
            VStack(alignment: .trailing, spacing: 12) {
                Button(tapDeletes ? "Tap deletes: on" : "Tap deletes: off") { tapDeletes.toggle() }
                Button("+3 on top") { prependThree() }
            }
            .buttonStyle(.borderedProminent)
            .padding(24)
        }
    }
}

// MARK: - Cell DSL

private struct VelocityUIBenchmarkCell: RenderView {
    let item: BenchmarkItem

    private static let blue = VColorDescriptor(red: 0, green: 0.48, blue: 1, alpha: 1)
    private static let captionPieces: [(String, ActionID?, URL?)] = [
        ("random string ", nil, nil),
        ("@anna", ActionID("user:anna"), nil),
        (" ", nil, nil),
        ("#swift", ActionID("tag:swift"), nil),
        (" \n ", nil, nil),
        ("read the story", nil, URL(string: "https://example.com/story")),
        (" and a longer note that keeps going for a while, so the caption has more lines than the "
            + "collapsed limit and ends with a tappable token that expands the whole post in place.", nil, nil)
    ]
    private static let caption = captionPieces.map(\.0).joined()
    private static let captionRuns = captionPieces.map { text, action, url in
        TextRun(
            length: text.utf16.count, font: .body,
            color: action == nil && url == nil ? .primary : blue, linkURL: url, action: action
        )
    }

    private var videoURL: URL? {
        guard abs(item.id) % 4 == 2 else { return nil }
        let clips = VideoFeedRow.videoURLs
        return clips[abs(item.id) / 4 % clips.count]
    }

    var renderBody: VStackNode {
        VStackNode(alignment: .leading, spacing: 8) {
            // Every fourth post is a video that plays on its own once 60% of it is on screen.
            if let clip = videoURL {
                AsyncVideoNode(url: clip, aspectRatio: 16.0 / 9.0, contentMode: .fill)
                    .autoplay(.onVisible(threshold: 0.6))
                    .loop(true)
                    .muted(true)
            } else {
                AsyncImageNode(url: item.imageURL, aspectRatio: CGFloat(item.aspectRatio), contentMode: .fill)
                    .cornerRadius(CGFloat(item.cornerRadius))
                    .placeholder(thumbnail: item.thumbnailData)
                    .placeholder(blurHash: item.blurHash)
            }
            TextNode(Self.caption, font: .body, runs: Self.captionRuns)
                .lineLimit(item.isExpanded ? nil : 3)
                .readMore("more", action: "expand")
            HStackNode(spacing: 4) {
                TextNode("jhon doe")
                SpacerNode()
                TextNode("11/12/12")
            }
        }
    }
}
