// TimelineModel.swift

import Foundation
import Observation

/// Where a timeline's posts come from.
enum TimelineSource: Hashable, Sendable {
    case trending
    case tag(String)

    var title: String {
        switch self {
        case .trending: "Trending"
        case .tag(let tag): "#\(tag)"
        }
    }
}

/// Posts of one timeline plus paging. Likes are local only (no login yet).
@MainActor @Observable
final class TimelineModel {
    private(set) var posts: [Post] = []
    private(set) var isLoading = false
    private(set) var reachedEnd = false
    private(set) var errorMessage: String?
    /// The reference time for "3h" labels; moved forward on refresh so labels stay stable while scrolling.
    private(set) var now = Date()

    let source: TimelineSource
    private let api: MastodonAPI
    /// Server-side cursor: offset for trends, the oldest status id for tags.
    private var offset = 0
    private var oldestID: String?

    init(source: TimelineSource, api: MastodonAPI) {
        self.source = source
        self.api = api
    }

    func loadFirstPage() async {
        guard posts.isEmpty, !isLoading else { return }
        await refresh()
    }

    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let statuses = try await fetch(offset: 0, maxID: nil)
            now = Date()
            offset = statuses.count
            oldestID = statuses.last?.id
            reachedEnd = statuses.isEmpty
            posts = Self.unique(statuses.map(Post.init(status:)))
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadMore() async {
        guard !isLoading, !reachedEnd, !posts.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let statuses = try await fetch(offset: offset, maxID: oldestID)
            offset += statuses.count
            oldestID = statuses.last?.id ?? oldestID
            reachedEnd = statuses.isEmpty
            let known = Set(posts.map(\.id))
            posts += Self.unique(statuses.map(Post.init(status:))).filter { !known.contains($0.id) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggleLike(_ id: Post.ID) {
        update(id) { post in
            post.isLiked.toggle()
            post.likes += post.isLiked ? 1 : -1
            if post.isLiked { post.likePulse += 1 }
        }
    }

    /// Double-tap only ever likes, like Threads and Instagram.
    func like(_ id: Post.ID) {
        guard let post = posts.first(where: { $0.id == id }), !post.isLiked else { return }
        toggleLike(id)
    }

    func expand(_ id: Post.ID) {
        update(id) { $0.isExpanded = true }
    }

    private func update(_ id: Post.ID, _ change: (inout Post) -> Void) {
        guard let i = posts.firstIndex(where: { $0.id == id }) else { return }
        change(&posts[i])
    }

    private func fetch(offset: Int, maxID: String?) async throws -> [Status] {
        switch source {
        case .trending: try await api.trendingStatuses(offset: offset)
        case .tag(let tag): try await api.tagTimeline(tag, maxID: maxID)
        }
    }

    /// Trends can repeat a post across pages; the feed needs unique ids.
    private static func unique(_ posts: [Post]) -> [Post] {
        var seen = Set<Post.ID>()
        return posts.filter { seen.insert($0.id).inserted }
    }
}
