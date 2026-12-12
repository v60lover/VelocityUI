// PostCell.swift

import Foundation
import VelocityUI

/// Taps a post cell can report through `onNodeTap`.
enum PostAction: Hashable, Sendable {
    case like, reply, boost, share, more, expand, profile
    case hashtag(String)
    case mention(URL)
}

/// One Threads-style post: avatar on the left, everything else in a column to its right,
/// a hairline under the post.
struct PostCell: RenderView {
    let post: Post
    let now: Date

    var renderBody: VStackNode {
        VStackNode(alignment: .leading, spacing: 0) {
            if let boostedBy = post.boostedBy {
                boostHeader(boostedBy)
            }
            HStackNode(alignment: .top, spacing: Style.gutter) {
                AsyncImageNode(url: post.avatarURL, aspectRatio: 1, contentMode: .fill)
                    .cornerRadius(Style.avatarSize / 2)
                    .frame(width: Style.avatarSize, height: Style.avatarSize)
                    .action(PostAction.profile)
                column
            }
            .padding(VEdgeInsets(
                top: post.boostedBy == nil ? 12 : 4, leading: Style.sideInset, bottom: 12, trailing: Style.sideInset))
            SpacerNode(minLength: 0.5).background(Style.hairline)
        }
    }

    // MARK: - Parts

    private func boostHeader(_ name: String) -> any RenderNode {
        HStackNode(alignment: .center, spacing: 6) {
            IconNode(systemName: "arrow.2.squarepath", size: 12, weight: .semibold, tint: Style.secondary)
            TextNode("\(name) reposted", font: Style.meta, color: Style.secondary, lineLimit: 1)
        }
        .padding(VEdgeInsets(top: 10, leading: Style.columnInset, bottom: 0, trailing: Style.sideInset))
    }

    private var column: VStackNode {
        VStackNode(alignment: .leading, spacing: 6) {
            header
            if let warning = post.contentWarning {
                TextNode(warning, font: Style.name, color: Style.text)
                if !post.isExpanded {
                    TextNode("Show content", font: Style.body, color: Style.link).action(PostAction.expand)
                }
            }
            if post.contentWarning == nil || post.isExpanded {
                content
            }
            actions.padding(VEdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
        }
    }

    private var header: HStackNode {
        let time = RelativeTime.short(from: post.createdAt, to: now)
        let text = "\(post.authorName)  \(time)"
        let nameLength = post.authorName.utf16.count
        let runs = [
            TextRun(length: nameLength, font: Style.name, color: Style.text, action: ActionID(PostAction.profile)),
            TextRun(length: text.utf16.count - nameLength, font: Style.body, color: Style.secondary),
        ]
        return HStackNode(alignment: .center, spacing: 8) {
            TextNode(text, font: Style.body, color: Style.text, lineLimit: 1,
                     lineBreakMode: .byTruncatingTail, runs: runs)
            SpacerNode()
            IconNode(systemName: "ellipsis", size: 15, weight: .semibold, tint: Style.text)
                .action(PostAction.more)
        }
    }

    @RenderNodeBuilder
    private var content: [any RenderNode] {
        if !post.body.text.isEmpty {
            TextNode(post.body.text, font: Style.body, color: Style.text, lineSpacing: 2, runs: bodyRuns)
                .lineLimit(post.isExpanded ? nil : 10)
                .readMore("more", color: Style.secondary, action: PostAction.expand)
        }
        if post.media.count == 1, let media = post.media.first {
            singleMedia(media).padding(VEdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
        } else if post.media.count > 1 {
            // A shelf takes no .padding() (asserts in Flattener); a spacer gives the gap instead.
            SpacerNode(minLength: 4)
            carousel
        }
        if let card = post.card {
            linkCard(card).padding(VEdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
        }
    }

    private var bodyRuns: [TextRun] {
        RichTextRuns.make(post.body, font: Style.body, color: Style.text, linkColor: Style.link)
    }

    // MARK: - Media

    /// Portrait photos are capped at 4:5 and panoramas at 2:1, like Threads crops them.
    private static func clampedAspect(_ media: Post.Media) -> CGFloat {
        CGFloat(min(max(media.aspect ?? 1, 0.8), 2))
    }

    private func singleMedia(_ media: Post.Media) -> any RenderNode {
        mediaNode(media, aspect: Self.clampedAspect(media))
    }

    private func mediaNode(_ media: Post.Media, aspect: CGFloat) -> any RenderNode {
        switch media.kind {
        case .image:
            return AsyncImageNode(url: media.previewURL, aspectRatio: aspect, contentMode: .fill)
                .cornerRadius(Style.mediaCorner)
                .placeholder(blurHash: media.blurHash)
        case .gifv, .video:
            return AsyncVideoNode(
                url: media.url, posterURL: media.previewURL, aspectRatio: aspect, contentMode: .fill,
                cornerRadius: Style.mediaCorner, blurHash: media.blurHash)
                .autoplay(.onVisible(threshold: 0.6))
                .loop(true)
                .muted(true)
        }
    }

    /// Fixed-size cards for now: one width for every photo (VelocityUI-lghu adds per-card width)
    /// and inside the text column (VelocityUI-arfg adds a leading inset so it can bleed right).
    private var carousel: any RenderNode {
        let cardWidth = Style.carouselHeight * 0.8
        return ShelfNode(items: post.media, id: \.id) { media in
            mediaNode(media, aspect: cardWidth / Style.carouselHeight)
        }
        .shelfHeight(Style.carouselHeight)
        .cardWidth(cardWidth)
        .renderID("carousel-\(post.id)")
    }

    private func linkCard(_ card: Post.LinkCard) -> any RenderNode {
        HStackNode(alignment: .center, spacing: 10) {
            if card.imageURL != nil {
                AsyncImageNode(url: card.imageURL, aspectRatio: 1, contentMode: .fill)
                    .cornerRadius(6)
                    .placeholder(blurHash: card.blurHash)
                    .frame(width: 56, height: 56)
            }
            VStackNode(alignment: .leading, spacing: 2) {
                TextNode(card.domain, font: Style.meta, color: Style.secondary, lineLimit: 1)
                TextNode(card.title, font: Style.cardTitle, color: Style.text, lineLimit: 2)
            }
        }
        .padding(8)
        .background(Style.cardFill, cornerRadius: 12)
    }

    // MARK: - Actions row

    private var actions: HStackNode {
        HStackNode(alignment: .center, spacing: 18) {
            actionButton(
                post.isLiked ? "heart.fill" : "heart", count: post.likes,
                tint: post.isLiked ? Style.like : Style.text, action: .like)
                .animation(.pulse(scale: 1.25, duration: 0.25), trigger: post.likePulse)
            actionButton("bubble.right", count: post.replies, tint: Style.text, action: .reply)
            actionButton("arrow.2.squarepath", count: post.boosts, tint: Style.text, action: .boost)
            actionButton("paperplane", count: 0, tint: Style.text, action: .share)
        }
    }

    private func actionButton(_ symbol: String, count: Int, tint: VColorDescriptor, action: PostAction) -> any RenderNode {
        HStackNode(alignment: .center, spacing: 4) {
            IconNode(systemName: symbol, size: 18, weight: .regular, tint: tint)
            if count > 0 {
                TextNode(CountFormat.short(count), font: Style.meta, color: Style.count, lineLimit: 1)
            }
        }
        .action(action)
    }
}
