// TimelineFeed.swift

import SwiftUI
import VelocityUI

/// One timeline drawn by VelocityUI: refresh, infinite scroll, likes, links, tags.
struct TimelineFeed: View {
    let model: TimelineModel
    let environment: RenderEnvironment
    let openTag: (String) -> Void
    let notice: (String) -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        AsyncFeed(items: model.posts, environment: environment) { post in
            PostCell(post: post, now: model.now)
        }
        .onNodeTap { post, action, _ in handle(action, on: post) }
        .onDoubleTap { post, _ in model.like(post.id) }
        .onLinkTap { _, url, _ in openURL(url) }
        .onRefresh { await model.refresh() }
        .onReachEnd { await model.loadMore() }
        .prefetchScreens(leading: 2, trailing: 1)
        .overlay {
            if model.posts.isEmpty {
                if let error = model.errorMessage {
                    ContentUnavailableView("Can't load posts", systemImage: "wifi.exclamationmark", description: Text(error))
                } else {
                    ProgressView()
                }
            }
        }
        .task { await model.loadFirstPage() }
    }

    private func handle(_ action: ActionID, on post: Post) {
        guard let action = action.rawValue.base as? PostAction else { return }
        switch action {
        case .like: model.toggleLike(post.id)
        case .expand: model.expand(post.id)
        case .hashtag(let tag): openTag(tag)
        case .mention(let url): openURL(url)
        case .profile: if let url = post.profileURL { openURL(url) }
        case .share, .more: if let url = post.webURL { openURL(url) }
        case .reply, .boost: notice("Replies and reposts need login (client v2)")
        }
    }
}
