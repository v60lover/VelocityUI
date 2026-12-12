// SwiftUIHeavyPostParts.swift
//
// The heavy cell's extra parts in plain SwiftUI: a horizontal ScrollView + LazyHStack shelf whose
// video cards play from onAppear to onDisappear, and reaction chips as fixed-size Text views.

import SwiftUI
import UIKit

struct SwiftUIPostShelf: View {
    let cards: [PostItem.ShelfCard]
    let imageSource: any ImageSource

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: HeavyStyle.cardSpacing) {
                ForEach(cards) { card in
                    Group {
                        switch card.content {
                        case .photo(let url):
                            Color.clear.overlay { SwiftUIPostImage(url: url, imageSource: imageSource) }
                        case .video(let video):
                            SwiftUIShelfVideo(video: video, imageSource: imageSource)
                        }
                    }
                    .frame(width: HeavyStyle.cardSize.width, height: HeavyStyle.cardSize.height)
                    .clipShape(RoundedRectangle(cornerRadius: PostStyle.mediaCorner))
                }
            }
        }
        .frame(height: HeavyStyle.cardSize.height)
    }
}

/// Poster under an AVPlayerLayer, playing while the card is on screen.
private struct SwiftUIShelfVideo: View {
    let video: PostItem.Video
    let imageSource: any ImageSource
    @State private var player: PostLoopingPlayer?

    var body: some View {
        Color.clear
            .overlay { SwiftUIPostImage(url: video.posterURL, imageSource: imageSource) }
            .overlay { if let player { SwiftUIPlayerLayer(player: player.player) } }
            .onAppear { player = PostLoopingPlayer(url: video.url) }
            .onDisappear {
                player?.stop()
                player = nil
            }
    }
}

struct SwiftUIReactions: View {
    let reactions: [PostItem.Reaction]

    var body: some View {
        VStack(alignment: .leading, spacing: HeavyStyle.chipSpacing) {
            ForEach(Array(HeavyStyle.reactionRows(reactions).enumerated()), id: \.offset) { _, row in
                HStack(spacing: HeavyStyle.chipSpacing) {
                    ForEach(row) { reaction in
                        Text(reaction.label)
                            .font(Font(HeavyStyle.chipFont))
                            .foregroundStyle(Color(PostStyle.count))
                            .lineLimit(1)
                            .frame(width: HeavyStyle.chipSize.width, height: HeavyStyle.chipSize.height)
                            .background(RoundedRectangle(cornerRadius: HeavyStyle.chipCorner).fill(Color(HeavyStyle.chipFill)))
                    }
                }
            }
        }
    }
}
