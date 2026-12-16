// HomeScreen.swift

import SwiftUI
import VelocityUI

/// Keeps one model and one RenderEnvironment per timeline, so switching tabs keeps loaded posts.
@MainActor @Observable
final class TimelineStore {
    struct Entry {
        let model: TimelineModel
        let environment: RenderEnvironment
    }

    // Filled lazily from `body`, so it must not trigger observation.
    @ObservationIgnored private var entries: [TimelineSource: Entry] = [:]
    private(set) var trending: [TrendingTag] = []
    /// The photo grid is its own feed, so it gets its own environment.
    @ObservationIgnored let photoEnvironment = RenderEnvironment()
    @ObservationIgnored let profileEnvironment = RenderEnvironment()
    var trendingTags: [String] { trending.map(\.name) }
    let api: MastodonAPI

    init(api: MastodonAPI) { self.api = api }

    func entry(for source: TimelineSource) -> Entry {
        if let entry = entries[source] { return entry }
        let entry = Entry(model: TimelineModel(source: source, api: api), environment: RenderEnvironment())
        entries[source] = entry
        return entry
    }

    func loadTrendingTags() async {
        guard trending.isEmpty else { return }
        trending = (try? await api.trendingTags())
            ?? ["photography", "caturday", "art"].map { TrendingTag(name: $0, history: nil) }
    }
}

/// Threads-like home: centered mark, two top tabs, the feed, and a bottom bar that switches
/// between the feed and tag search.
struct HomeScreen: View {
    @State private var store = TimelineStore(api: MastodonAPI())
    @State private var section: Page = .home
    @State private var tab: Tab = .trending
    @State private var selectedTag = "photography"
    @State private var notice: String?

    enum Tab: String, CaseIterable { case trending = "Trending", tags = "Tags", photos = "Photos", profile = "Profile" }
    enum Page { case home, search }

    private var source: TimelineSource {
        tab == .trending ? .trending : .tag(selectedTag)
    }

    var body: some View {
        VStack(spacing: 0) {
            switch section {
            case .home:
                header
                if tab == .tags { tagChips }
                Divider()
                feed
            case .search:
                SearchScreen(api: store.api, trending: store.trending, openTag: open(tag:))
            }
            BottomBar(section: $section) { notice = "Needs login (client v2)" }
        }
        .background(Color.white)
        .overlay(alignment: .bottom) { noticeBanner }
        .task { await store.loadTrendingTags() }
    }

    private var header: some View {
        VStack(spacing: 10) {
            Image(systemName: "at")
                .font(.system(size: 26, weight: .bold))
                .padding(.top, 4)
            HStack(spacing: 0) {
                ForEach(Tab.allCases, id: \.self) { item in
                    Button { tab = item } label: {
                        VStack(spacing: 8) {
                            Text(item.rawValue)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(tab == item ? Color.primary : Color.secondary)
                            Rectangle()
                                .fill(tab == item ? Color.primary : Color.clear)
                                .frame(height: 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var tagChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(chipTags, id: \.self) { tag in
                    Button { selectedTag = tag } label: {
                        Text("#\(tag)")
                            .font(.system(size: 14, weight: .medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .foregroundStyle(tag == selectedTag ? Color.white : Color.primary)
                            .background(Capsule().fill(tag == selectedTag ? Color.black : Color(white: 0.94)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private var chipTags: [String] {
        let tags = store.trendingTags
        return tags.contains(selectedTag) ? tags : [selectedTag] + tags
    }

    /// `.id(source)` gives each timeline its own AsyncFeed: a feed's environment is captured
    /// at view identity.
    @ViewBuilder
    private var feed: some View {
        if tab == .photos {
            PhotoGrid(model: store.entry(for: .trending).model, environment: store.photoEnvironment)
        } else if tab == .profile {
            ProfileGrid(model: store.entry(for: .trending).model, environment: store.profileEnvironment)
        } else {
            let entry = store.entry(for: source)
            TimelineFeed(
                model: entry.model, environment: entry.environment,
                openTag: open(tag:),
                notice: { notice = $0 })
            .id(source)
        }
    }

    private func open(tag: String) {
        selectedTag = tag.lowercased()
        tab = .tags
        section = .home
    }

    @ViewBuilder
    private var noticeBanner: some View {
        if let notice {
            Text(notice)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Capsule().fill(Color.black.opacity(0.85)))
                .padding(.bottom, 70)
                .task(id: notice) {
                    try? await Task.sleep(for: .seconds(2))
                    self.notice = nil
                }
        }
    }
}

/// Threads' five-icon bottom bar. Home and Search work; the rest need login (client v2).
private struct BottomBar: View {
    @Binding var section: HomeScreen.Page
    let needsLogin: () -> Void

    private static let items: [(symbol: String, section: HomeScreen.Page?)] = [
        ("house", .home), ("magnifyingglass", .search), ("plus.square", nil), ("heart", nil), ("person", nil),
    ]

    var body: some View {
        HStack {
            ForEach(Self.items, id: \.symbol) { item in
                let selected = item.section == section
                Button {
                    if let target = item.section { section = target } else { needsLogin() }
                } label: {
                    Image(systemName: selected && item.symbol == "house" ? "house.fill" : item.symbol)
                        .font(.system(size: 22, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.primary : Color(white: 0.6))
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 4)
        .background(Color.white)
        .overlay(alignment: .top) { Divider() }
    }
}
