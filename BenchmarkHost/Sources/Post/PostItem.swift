// PostItem.swift

import Foundation

/// One social-feed post for the heavy `--cell post` benchmark. Every runtime draws the same
/// fields, so the comparison measures the engine, not a difference in content.
struct PostItem: Sendable, Identifiable, Equatable {
    struct Span: Sendable, Equatable {
        enum Kind: Sendable { case mention, hashtag, link }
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

    let id: Int
    let authorName: String
    let avatarURL: URL
    let timeLabel: String
    let body: String
    let spans: [Span]
    let media: [Media]
    let replies: Int
    let boosts: Int
    let likes: Int

    /// "name  3h", the first line of the post.
    var headerText: String { "\(authorName)  \(timeLabel)" }
}

enum PostCount {
    /// 950 -> "950", 1234 -> "1.2K".
    static func short(_ n: Int) -> String {
        n < 1_000 ? "\(n)" : String(format: "%.1fK", Double(n) / 1_000)
    }
}
