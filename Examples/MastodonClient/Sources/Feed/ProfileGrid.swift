// ProfileGrid.swift

import SwiftUI
import VelocityUI

/// Instagram-style profile: a 3-column grid that opens into a vertical feed of the same posts,
/// scrolled to the tapped one. Closing (back button or a rightward drag) lands in the grid cell
/// of the post the feed shows at that moment.
struct ProfileGrid: View {
    let model: TimelineModel
    let environment: RenderEnvironment
    @State private var gridZoom = FeedZoomSource<String>()
    @State private var feedZoom = FeedZoomSource<String>()
    @State private var selected: PhotoTile?

    var body: some View {
        let tiles = PhotoTile.tiles(from: model.posts)
        AsyncFeed(items: tiles, environment: environment,
                  layout: .grid(columns: 3, spacing: 2)) { tile in
            PhotoCell(tile: tile)
        }
        .onTap { tile, _ in selected = tile }
        .onReachEnd { await model.loadMore() }
        .zoomSource(gridZoom)
        .zoomDetail(item: $selected, source: gridZoom, destination: feedZoom) { _ in
            ProfileFeed(tiles: tiles, environment: environment, zoom: feedZoom) { selected = nil }
        }
        .overlay {
            if model.posts.isEmpty { ProgressView() }
        }
        .task { await model.loadFirstPage() }
    }
}

/// The vertical feed the grid opens into. It shares the grid's environment, so images the grid
/// already fetched come from the same caches.
private struct ProfileFeed: View {
    let tiles: [PhotoTile]
    let environment: RenderEnvironment
    let zoom: FeedZoomSource<String>
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button(action: close) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 20, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .foregroundStyle(.primary)
                Text("Posts").font(.system(size: 17, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 4)
            AsyncFeed(items: tiles, environment: environment) { tile in
                ProfilePostCell(tile: tile)
            }
            .zoomSource(zoom)
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
    }
}

/// Name, photo at its own aspect, caption. The zoom lands on the photo: the cell's largest image.
private struct ProfilePostCell: RenderView {
    let tile: PhotoTile

    var renderBody: VStackNode {
        VStackNode(alignment: .leading, spacing: 0) {
            TextNode(tile.authorName, font: Style.name, color: Style.text, lineLimit: 1)
                .padding(VEdgeInsets(top: 10, leading: Style.sideInset, bottom: 10, trailing: Style.sideInset))
            AsyncImageNode(url: tile.previewURL, aspectRatio: CGFloat(tile.aspect), contentMode: .fill)
                .placeholder(blurHash: tile.blurHash)
            TextNode(tile.text, font: Style.body, color: Style.text, lineLimit: 3)
                .padding(VEdgeInsets(top: 8, leading: Style.sideInset, bottom: 16, trailing: Style.sideInset))
        }
    }
}
