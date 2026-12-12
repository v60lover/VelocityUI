// PostItem.swift

import Foundation

/// One social-feed post for the heavy `--cell post` benchmark. Every runtime draws the same
/// fields, so the comparison measures the engine, not a difference in content.
struct PostItem: Sendable, Identifiable, Equatable {
    struct Span: Sendable, Equatable {
        enum Kind: Sendable { case mention, hashtag, link, bold, italic, code }
        /// UTF-16 offsets into `body`, the unit NSAttributedString, AttributedString and TextRun share.
        let location: Int
        let length: Int
        let kind: Kind
    }

    struct Media: Sendable, Equatable {
        let url: URL
        /// Width / height of the source photo.
        let aspectRatio: Double
    }

    /// A muted looping clip played from a local file, shown instead of photos.
    struct Video: Sendable, Equatable {
        let url: URL
        let posterURL: URL
        /// Width / height of the video box.
        let aspectRatio: Double
    }

    /// One card of the heavy cell's horizontal shelf.
    struct ShelfCard: Sendable, Equatable, Identifiable {
        enum Content: Sendable, Equatable {
            case photo(URL)
            case video(Video)
        }
        let id: Int
        let content: Content

        /// The photo, or the video's poster.
        var imageURL: URL {
            switch content {
            case .photo(let url): url
            case .video(let video): video.posterURL
            }
        }
    }

    struct Reaction: Sendable, Equatable, Identifiable {
        let id: Int
        let emoji: String
        let count: Int
        var label: String { "\(emoji) \(PostCount.short(count))" }
    }

    let id: Int
    let authorName: String
    let avatarURL: URL
    let timeLabel: String
    let body: String
    let spans: [Span]
    let media: [Media]
    /// When set, `media` is empty.
    let video: Video?
    let replies: Int
    let boosts: Int
    let likes: Int
    /// Heavy cell only (`--cell heavy`): replaces `media` and `video` when set.
    var shelf: [ShelfCard] = []
    /// Heavy cell only: a fixed grid of reaction chips under the text.
    var reactions: [Reaction] = []

    /// "name  3h", the first line of the post.
    var headerText: String { "\(authorName)  \(timeLabel)" }
}

enum PostCount {
    /// 950 -> "950", 1234 -> "1.2K".
    static func short(_ n: Int) -> String {
        n < 1_000 ? "\(n)" : String(format: "%.1fK", Double(n) / 1_000)
    }
}
