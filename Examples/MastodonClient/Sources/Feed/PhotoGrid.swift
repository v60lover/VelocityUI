// PhotoGrid.swift

import SwiftUI
import VelocityUI

/// One photo from a post, as a grid tile and as the detail it opens.
struct PhotoTile: Identifiable, Sendable, Equatable {
    let id: String
    let previewURL: URL?
    let fullURL: URL?
    let aspect: Double
    let blurHash: String?
    /// Set for a video or GIF post; `previewURL` is then its poster.
    let videoURL: URL?
    let authorName: String
    let authorHandle: String
    let text: String

    /// The first image of every post that has one; with `videos`, a post's first video or GIF too.
    static func tiles(from posts: [Post], videos: Bool = false) -> [PhotoTile] {
        posts.compactMap { post in
            guard let media = post.media.first(where: { videos || $0.kind == .image }) else { return nil }
            let isVideo = media.kind != .image
            return PhotoTile(
                id: post.id, previewURL: media.previewURL,
                fullURL: isVideo ? media.previewURL : media.url ?? media.previewURL,
                aspect: media.aspect ?? 1, blurHash: media.blurHash, videoURL: isVideo ? media.url : nil,
                authorName: post.authorName, authorHandle: post.authorHandle, text: post.body.text
            )
        }
    }

    /// The tile's media node: a muted looping video for a video post, else the photo.
    func mediaNode(aspect: CGFloat) -> any RenderNode {
        if let videoURL {
            return AsyncVideoNode(
                url: videoURL, posterURL: previewURL, aspectRatio: aspect, contentMode: .fill,
                cornerRadius: 0, blurHash: blurHash)
                .autoplay(.onVisible(threshold: 0.6))
                .loop(true)
                .muted(true)
        }
        return AsyncImageNode(url: previewURL, aspectRatio: aspect, contentMode: .fill)
            .placeholder(blurHash: blurHash)
    }
}

struct PhotoCell: RenderView {
    let tile: PhotoTile

    var renderBody: VStackNode {
        VStackNode { tile.mediaNode(aspect: 1) }
    }
}

/// Explore-style 3-column photo grid. Tapping a photo zooms it open into a detail screen; the
/// back button zooms it back into its cell.
struct PhotoGrid: View {
    let model: TimelineModel
    let environment: RenderEnvironment
    @State private var zoom = FeedZoomSource<String>()
    @State private var selected: PhotoTile?

    var body: some View {
        let tiles = PhotoTile.tiles(from: model.posts)
        AsyncFeed(items: tiles, environment: environment,
                  layout: .grid(columns: 3, spacing: 2)) { tile in
            PhotoCell(tile: tile)
        }
        .onTap { tile, _ in selected = tile }
        .onReachEnd { await model.loadMore() }
        .zoomSource(zoom)
        .zoomDetail(item: $selected, source: zoom) { _ in
            PhotoPager(tiles: tiles, selected: $selected)
        }
        .overlay {
            if model.posts.isEmpty { ProgressView() }
        }
        .task { await model.loadFirstPage() }
    }
}

/// Swipes sideways between photos. Paging sets `selected`, so the close lands in the cell of
/// the photo shown last.
private struct PhotoPager: View {
    let tiles: [PhotoTile]
    @Binding var selected: PhotoTile?

    var body: some View {
        let page = Binding<String>(
            get: { selected?.id ?? "" },
            set: { id in if let tile = tiles.first(where: { $0.id == id }) { selected = tile } }
        )
        TabView(selection: page) {
            ForEach(tiles) { tile in
                PhotoDetail(tile: tile) { selected = nil }.tag(tile.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .background(Color.black.ignoresSafeArea())
    }
}

private struct PhotoDetail: View {
    let tile: PhotoTile
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: close) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 44, height: 44)
            }
            .foregroundStyle(.white)
            Spacer(minLength: 0)
            AsyncImage(url: tile.fullURL, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                if let image = phase.image {
                    image.resizable().transition(.opacity)
                } else {
                    ZoomHeroPlaceholder(id: tile.id, blurHash: tile.blurHash)
                }
            }
            // The hero frame must be the photo itself, not the full-width row around it.
            .aspectRatio(tile.aspect, contentMode: .fit)
            .zoomHero(id: tile.id)
            .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 4) {
                Text(tile.authorName).font(.system(size: 15, weight: .semibold))
                Text(tile.authorHandle).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                Text(tile.text).font(.system(size: 14)).lineLimit(3)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color.black.ignoresSafeArea())
    }
}
