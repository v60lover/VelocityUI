// HeavyPost.swift

import Foundation

/// The `--cell heavy` variant of a post: the same author, counts and media choice as the post
/// cell, plus a horizontal shelf of 6-10 photo/video cards, long rich text (bold, italic,
/// inline code, mixed scripts, emoji sequences) and a grid of reaction chips. Built from a
/// separate generator, so the `post` cell's data stays exactly as it was.
enum HeavyPost {
    static func make(from post: PostItem) -> PostItem {
        var rng = SplitMix64(seed: 0x4EA7_0000 &+ UInt64(post.id))
        let (body, spans) = makeBody(rng: &rng)
        var heavy = PostItem(
            id: post.id, authorName: post.authorName, avatarURL: post.avatarURL,
            timeLabel: post.timeLabel, body: body, spans: spans, media: [], video: nil,
            replies: post.replies, boosts: post.boosts, likes: post.likes
        )
        if !post.media.isEmpty || post.video != nil {
            heavy.shelf = makeShelf(postID: post.id, rng: &rng)
        }
        heavy.reactions = (0..<HeavyStyle.reactionCount).map { k in
            PostItem.Reaction(id: k, emoji: reactionEmoji[Int(rng.next() % UInt64(reactionEmoji.count))],
                              count: 1 + Int(rng.next() % 999))
        }
        return heavy
    }

    /// 6-10 cards, photo first, then alternating photo and video.
    private static func makeShelf(postID: Int, rng: inout SplitMix64) -> [PostItem.ShelfCard] {
        let photos = BenchmarkPhotoIDs.table
        let count = 6 + Int(rng.next() % 5)
        let w = Int(HeavyStyle.cardSize.width * 3), h = Int(HeavyStyle.cardSize.height * 3)
        return (0..<count).map { k in
            if k % 2 == 1 {
                return .init(id: k, content: .video(PostVideoLibrary.video(at: postID * 5 + k)))
            }
            let photoID = photos[(postID * 11 + k) % photos.count]
            let url = URL(string: "https://images.unsplash.com/photo-\(photoID)?w=\(w)&h=\(h)&fit=crop&q=80")!
            return .init(id: k, content: .photo(url))
        }
    }

    /// 30-120 tokens: plain words mixed with links, mentions, bold, italic, inline code,
    /// Arabic / Hindi / Japanese / Cyrillic words and multi-codepoint emoji.
    private static func makeBody(rng: inout SplitMix64) -> (String, [PostItem.Span]) {
        var text = ""
        var spans: [PostItem.Span] = []
        let tokenCount = 30 + Int(rng.next() % 91)
        for i in 0..<tokenCount {
            if i > 0 { text += " " }
            let roll = Int(rng.next() % 100)
            let token: String
            let kind: PostItem.Span.Kind?
            switch roll {
            case 0..<5: token = "@" + pick(handles, &rng); kind = .mention
            case 5..<9: token = "#" + pick(hashtags, &rng); kind = .hashtag
            case 9..<12: token = pick(links, &rng); kind = .link
            case 12..<18: token = pick(words, &rng); kind = .bold
            case 18..<24: token = pick(words, &rng); kind = .italic
            case 24..<28: token = pick(code, &rng); kind = .code
            case 28..<38: token = pick(scripts, &rng); kind = nil
            case 38..<46: token = pick(emoji, &rng); kind = nil
            default: token = pick(words, &rng); kind = nil
            }
            if let kind {
                spans.append(.init(location: text.utf16.count, length: token.utf16.count, kind: kind))
            }
            text += token
        }
        return (text, spans)
    }

    private static func pick(_ list: [String], _ rng: inout SplitMix64) -> String {
        list[Int(rng.next() % UInt64(list.count))]
    }

    private static let handles = ["anna", "lucas", "mei", "omar", "sofia", "swiftdev", "ios_news"]
    private static let hashtags = ["swift", "ios", "photography", "travel", "design", "opensource"]
    private static let links = ["example.com/story", "swift.org/blog", "github.com/velocityui"]
    private static let code = ["let x = 42", "await load()", "[weak self]", "CALayer", "@MainActor"]
    private static let scripts = ["مرحبا", "شكرا جزيلا", "नमस्ते", "धन्यवाद", "こんにちは", "ありがとう", "привет", "спасибо", "你好"]
    private static let emoji = ["👨‍👩‍👧‍👦", "🏳️‍🌈", "🇯🇵", "👍🏽", "🧑🏻‍💻", "❤️‍🔥", "🎉", "😂", "🔥", "🫶🏾"]
    private static let words = [
        "the", "today", "we", "shipped", "new", "release", "and", "it", "feels", "fast", "morning",
        "river", "coffee", "light", "photos", "week", "layout", "text", "rendering", "scrolling",
        "phones", "still", "hard", "worth", "thanks", "everyone", "build", "rain", "city", "night",
    ]
    private static let reactionEmoji = ["❤️", "😂", "🔥", "👍", "🎉", "😮", "😢", "👀", "🚀", "🙏", "💯", "🤯"]
}
