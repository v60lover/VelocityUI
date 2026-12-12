// MastodonModels.swift

import Foundation

/// The subset of the Mastodon REST entities the client reads. Decoded with
/// `.convertFromSnakeCase`, so property names are the camelCase form of the JSON keys.
struct Status: Decodable, Sendable {
    let id: String
    let createdAt: Date
    let account: Account
    let content: String
    let spoilerText: String
    let sensitive: Bool
    let url: String?
    let repliesCount: Int
    let reblogsCount: Int
    let favouritesCount: Int
    let mediaAttachments: [MediaAttachment]
    let card: PreviewCard?
    let reblog: Box<Status>?
    let emojis: [CustomEmoji]
}

/// Lets `Status` hold a nested `Status` (a boost wraps the original post).
final class Box<Value: Decodable & Sendable>: Decodable, Sendable {
    let value: Value
    init(from decoder: Decoder) throws { value = try Value(from: decoder) }
}

struct Account: Decodable, Sendable {
    let id: String
    let username: String
    let acct: String
    let displayName: String
    let avatarStatic: String
    let url: String?
    let bot: Bool
    let emojis: [CustomEmoji]
}

struct MediaAttachment: Decodable, Sendable {
    enum Kind: String, Decodable, Sendable { case image, gifv, video, audio, unknown }

    let id: String
    let type: Kind
    let url: String?
    let previewUrl: String?
    let description: String?
    let blurhash: String?
    let meta: Meta?

    struct Meta: Decodable, Sendable {
        let small: Size?
        let original: Size?
    }

    struct Size: Decodable, Sendable {
        let width: Double?
        let height: Double?
        let aspect: Double?
    }

    /// Width / height of the preview, or nil when the server did not send it.
    var aspect: Double? {
        if let a = meta?.small?.aspect ?? meta?.original?.aspect, a > 0 { return a }
        if let w = meta?.small?.width, let h = meta?.small?.height, h > 0 { return w / h }
        return nil
    }
}

struct PreviewCard: Decodable, Sendable {
    let url: String
    let title: String
    let providerName: String
    let image: String?
    let blurhash: String?
}

struct CustomEmoji: Decodable, Sendable {
    let shortcode: String
    let staticUrl: String
}

struct TrendingTag: Decodable, Sendable {
    let name: String
    /// Daily usage, newest day first; usually the last 7 days.
    let history: [Day]?

    struct Day: Decodable, Sendable {
        let uses: String
    }

    /// Posts with this tag over the days in `history`.
    var recentUses: Int {
        (history ?? []).reduce(0) { $0 + (Int($1.uses) ?? 0) }
    }
}
