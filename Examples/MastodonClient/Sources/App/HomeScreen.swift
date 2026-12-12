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
    private(set) var trendingTags: [String] = []
    let api: MastodonAPI

    init(api: MastodonAPI) { self.api = api }

    func entry(for source: TimelineSource) -> Entry {
        if let entry = entries[source] { return entry }
        let entry = Entry(model: TimelineModel(source: source, api: api), environment: RenderEnvironment())
        entries[source] = entry
        return entry
    }

    func loadTrendingTags() async {
        guard trendingTags.isEmpty else { return }
        trendingTags = (try? await api.trendingTags().map(\.name)) ?? ["photography", "caturday", "art"]
    }
}

/// Threads-like home: centered mark, two top tabs, the feed, and a bottom bar.
struct HomeScreen: View {
    @State private var store = TimelineStore(api: MastodonAPI())
    @State private var tab: Tab = .trending
    @State private var selectedTag = "photography"
    @State private var notice: String?

    enum Tab: String, CaseIterable { case trending = "Trending", tags = "Tags" }

    private var source: TimelineSource {
        tab == .trending ? .trending : .tag(selectedTag)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if tab == .tags { tagChips }
            Divider()
            feed
            BottomBar { notice = "Needs login (client v2)" }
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
    private var feed: some View {
        let entry = store.entry(for: source)
        return TimelineFeed(
            model: entry.model, environment: entry.environment,
            openTag: { tag in
                selectedTag = tag.lowercased()
                tab = .tags
            },
            notice: { notice = $0 })
        .id(source)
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

/// Threads' five-icon bottom bar. Only Home works until the client has login.
private struct BottomBar: View {
    let needsLogin: () -> Void

    var body: some View {
        HStack {
            ForEach(["house.fill", "magnifyingglass", "plus.square", "heart", "person"], id: \.self) { symbol in
                Button {
                    if symbol != "house.fill" { needsLogin() }
                } label: {
                    Image(systemName: symbol)
                        .font(.system(size: 22, weight: symbol == "house.fill" ? .semibold : .regular))
                        .foregroundStyle(symbol == "house.fill" ? Color.primary : Color(white: 0.6))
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
