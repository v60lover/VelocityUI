// VelocityUIWarmUpRuntimeViewController.swift

import SwiftUI
import UIKit
import VelocityUI

/// Live-only demo for `AsyncFeed.warmUp`: the feed is warmed while this launcher is on screen,
/// then opened on tap. With warm-up on, the first grid screen shows photos, GIFs and video posters
/// instead of placeholders; a strip at the bottom of the feed shows `warmUpStats`.
/// Built only from public API.
@MainActor
final class VelocityUIWarmUpRuntimeViewController: UIHostingController<WarmUpLauncherView> {
    init(items: [BenchmarkItem]) {
        let model = WarmUpDemoModel(items: items)
        super.init(rootView: WarmUpLauncherView(model: model))
        title = "VelocityUI — Warm Up"
        model.open = { [weak self] in
            let feedVC = UIHostingController(rootView: WarmUpFeedScreen(model: model))
            feedVC.title = "Warmed feed"
            self?.navigationController?.pushViewController(feedVC, animated: true)
        }
        Task { await model.loadGIFs() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// One grid tile, same mix as the video feed demo: square photos, videos and GIFs.
struct WarmUpCell: RenderView {
    let tile: VideoFeedRow

    var renderBody: VStackNode {
        VStackNode(spacing: 0) {
            if case .image(let item) = tile {
                AsyncImageNode(url: item.imageURL, aspectRatio: 1, contentMode: .fill)
                    .placeholder(blurHash: item.blurHash)
            }
            if case .video(_, let clip) = tile {
                AsyncVideoNode(url: clip.url, posterURL: clip.posterURL, aspectRatio: 1, contentMode: .fill)
                    .autoplay(.onVisible(threshold: 0.6))
                    .loop(true)
                    .muted(true)
            }
            if case .gif(_, let url) = tile {
                AsyncGIFNode(url: url, aspectRatio: 1, contentMode: .fill)
            }
        }
    }
}

@MainActor
final class WarmUpDemoModel: ObservableObject {
    enum Phase: Equatable { case idle, warming, warmed }

    @Published var warmEnabled = true
    @Published private(set) var phase = Phase.idle
    @Published private(set) var rows: [VideoFeedRow] = []
    /// A fresh environment per session, so "warm-up off" really starts from empty caches.
    private(set) var environment = RenderEnvironment()
    private let items: [BenchmarkItem]
    private var warmTask: Task<Void, Never>?
    var open: () -> Void = {}

    init(items: [BenchmarkItem]) { self.items = items }

    func loadGIFs() async {
        let gifs = await Task.detached(priority: .userInitiated) { (try? GIFFixtureFactory.urls()) ?? [] }.value
        rows = VideoFeedRow.mix(items, gifs: gifs)
        newSession()
    }

    /// The same feed value the next screen mounts: warmUp reads its layout, padding and cells.
    func makeFeed() -> AsyncFeed<VideoFeedRow, WarmUpCell> {
        AsyncFeed(
            items: rows, environment: environment,
            layout: .grid(columns: VideoFeedRow.columns, spacing: VideoFeedRow.spacing)
        ) { WarmUpCell(tile: $0) }
            .contentPadding(.horizontal, 8)
    }

    /// Drops every cache and, with warm-up on, warms the first screen again.
    func newSession() {
        warmTask?.cancel()
        environment = RenderEnvironment()
        phase = .idle
        guard warmEnabled, !rows.isEmpty else { return }
        phase = .warming
        // About one screen of a 3-column grid.
        let task = makeFeed().warmUp(first: 21)
        warmTask = task
        Task { [weak self] in
            await task.value
            guard let self, self.warmTask == task, !task.isCancelled else { return }
            self.phase = .warmed
        }
    }
}

struct WarmUpLauncherView: View {
    @ObservedObject var model: WarmUpDemoModel

    var body: some View {
        VStack(spacing: 24) {
            Toggle("Warm up", isOn: $model.warmEnabled)
                .onChange(of: model.warmEnabled) { model.newSession() }
            Text(status).foregroundStyle(.secondary)
            Button("Open feed") { model.open() }
                .buttonStyle(.borderedProminent)
                .disabled(model.rows.isEmpty)
            Button("New session (empty caches)") { model.newSession() }
        }
        .padding(32)
    }

    private var status: String {
        if model.rows.isEmpty { return "loading GIF fixtures…" }
        switch model.phase {
        case .idle: return "not warmed"
        case .warming: return "warming…"
        case .warmed: return "warmed"
        }
    }
}

struct WarmUpFeedScreen: View {
    @ObservedObject var model: WarmUpDemoModel

    var body: some View {
        model.makeFeed()
            .overlay(alignment: .bottom) {
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    let s = model.environment.warmUpStats
                    Text("layout \(s.layoutHits)/\(s.layoutHits + s.layoutMisses) · "
                        + "media \(s.imageHits)/\(s.imageHits + s.imageMisses) · warmed \(s.warmedItems)")
                        .font(.footnote.monospacedDigit())
                        .padding(10)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 24)
                }
            }
    }
}
