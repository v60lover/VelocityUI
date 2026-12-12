// Post.swift

import Foundation

/// Everything one feed cell draws, computed once off the JSON so `renderBody` only reads values.
struct Post: Identifiable, Sendable, Equatable {
    struct Media: Sendable, Equatable {
        enum Kind: Sendable, Equatable { case image, gifv, video }
        let id: String
        let kind: Kind
        let url: URL?
        let previewURL: URL?
        /// Width / height; nil when the server did not send a size.
        let aspect: Double?
        let blurHash: String?
    }

    struct LinkCard: Sendable, Equatable {
        let url: URL
        let title: String
        let domain: String
        let imageURL: URL?
        let blurHash: String?
    }

    /// The feed's row id: the wrapper id for a boost, so the same post boosted twice is two rows.
    let id: String
    let createdAt: Date
    let boostedBy: String?
    let authorName: String
    let authorHandle: String
    let avatarURL: URL?
    let profileURL: URL?
    let contentWarning: String?
    let body: RichText
    let media: [Media]
    let card: LinkCard?
    let webURL: URL?
    var replies: Int
    var boosts: Int
    var likes: Int

    // Local UI state.
    var isLiked = false
    var isExpanded = false
    /// Bumped on every like so the heart plays its pulse once.
    var likePulse = 0
}

extension Post {
    init(status wrapper: Status) {
        let status = wrapper.reblog?.value ?? wrapper
        let emoji = status.emojis + status.account.emojis
        id = wrapper.id
        createdAt = status.createdAt
        boostedBy = wrapper.reblog == nil ? nil : Self.displayName(of: wrapper.account)
        authorName = Self.displayName(of: status.account)
        authorHandle = status.account.acct
        avatarURL = URL(string: status.account.avatarStatic)
        profileURL = status.account.url.flatMap(URL.init(string:))
        contentWarning = status.spoilerText.isEmpty ? nil : status.spoilerText
        body = MastodonHTML.parse(Self.strippingEmoji(status.content, emoji))
        media = status.mediaAttachments.compactMap(Self.media)
        card = status.mediaAttachments.isEmpty ? status.card.flatMap(Self.card) : nil
        webURL = status.url.flatMap(URL.init(string:))
        replies = status.repliesCount
        boosts = status.reblogsCount
        likes = status.favouritesCount
    }

    private static func displayName(of account: Account) -> String {
        let name = strippingEmoji(account.displayName, account.emojis).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? account.username : name
    }

    /// Drops `:shortcode:` custom emoji until VelocityUI can draw images inline in text
    /// (VelocityUI-ezo.2.15).
    private static func strippingEmoji(_ string: String, _ emoji: [CustomEmoji]) -> String {
        emoji.reduce(string) { $0.replacingOccurrences(of: ":\($1.shortcode):", with: "") }
    }

    private static func media(_ attachment: MediaAttachment) -> Media? {
        let kind: Media.Kind
        switch attachment.type {
        case .image: kind = .image
        case .gifv: kind = .gifv
        case .video: kind = .video
        case .audio, .unknown: return nil
        }
        return Media(
            id: attachment.id, kind: kind,
            url: attachment.url.flatMap(URL.init(string:)),
            previewURL: attachment.previewUrl.flatMap(URL.init(string:)),
            aspect: attachment.aspect, blurHash: attachment.blurhash)
    }

    private static func card(_ card: PreviewCard) -> LinkCard? {
        guard let url = URL(string: card.url), !card.title.isEmpty else { return nil }
        let domain = card.providerName.isEmpty ? (url.host() ?? "") : card.providerName
        return LinkCard(
            url: url, title: card.title, domain: domain,
            imageURL: card.image.flatMap(URL.init(string:)), blurHash: card.blurhash)
    }
}
