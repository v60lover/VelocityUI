// PostDataset.swift

import Foundation

/// Deterministic posts: the same seed gives the same text, spans, media and counts on every run
/// and in every runtime.
enum PostDataset {
    static func generate(count: Int, seed: UInt64 = 0, heavy: Bool = false) -> [PostItem] {
        var rng = PostRNG(state: seed &+ 0x9E37_79B9_7F4A_7C15)
        let posts = (0..<count).map { makePost(id: $0, rng: &rng) }
        return heavy ? posts.map(HeavyPost.make) : posts
    }

    private static func makePost(id: Int, rng: inout PostRNG) -> PostItem {
        let name = names[rng.below(names.count)]
        let (body, spans) = makeBody(rng: &rng)
        let photos = BenchmarkPhotoIDs.table
        let avatarID = photos[(id * 7 + 3) % photos.count]
        let media = (0..<mediaCount(rng: &rng)).map { k -> PostItem.Media in
            let ratio = ratios[rng.below(ratios.count)]
            let w = 800
            let h = max(1, Int(Double(w) / ratio))
            let photoID = photos[(id * 5 + k) % photos.count]
            return PostItem.Media(
                url: URL(string: "https://images.unsplash.com/photo-\(photoID)?w=\(w)&h=\(h)&fit=crop&q=80")!,
                aspectRatio: ratio
            )
        }
        // Every third post shows a video, as in a typical Mastodon timeline. Its photos are still
        // drawn from the generator so every other post keeps the same text and counts.
        let video = id % 3 == 2 ? PostVideoLibrary.video(at: id / 3) : nil
        return PostItem(
            id: id,
            authorName: name,
            avatarURL: URL(string: "https://images.unsplash.com/photo-\(avatarID)?w=108&h=108&fit=crop&q=80")!,
            timeLabel: "\(1 + rng.below(23))h",
            body: body,
            spans: spans,
            media: video == nil ? media : [],
            video: video,
            replies: rng.below(80),
            boosts: rng.below(300),
            likes: rng.below(2_400)
        )
    }

    /// 30% text only, 35% one photo, 15% two, 10% three, 10% four.
    private static func mediaCount(rng: inout PostRNG) -> Int {
        switch rng.below(20) {
        case 0..<6: 0
        case 6..<13: 1
        case 13..<16: 2
        case 16..<18: 3
        default: 4
        }
    }

    /// 6-90 words, roughly 1-10 lines at phone width, with mentions, hashtags, links and emoji mixed in.
    private static func makeBody(rng: inout PostRNG) -> (String, [PostItem.Span]) {
        var text = ""
        var spans: [PostItem.Span] = []
        let wordCount = 6 + rng.below(85)
        for i in 0..<wordCount {
            if i > 0 { text += " " }
            let roll = rng.below(100)
            let token: String
            let kind: PostItem.Span.Kind?
            switch roll {
            case 0..<7: token = "@" + handles[rng.below(handles.count)]; kind = .mention
            case 7..<12: token = "#" + hashtags[rng.below(hashtags.count)]; kind = .hashtag
            case 12..<15: token = links[rng.below(links.count)]; kind = .link
            case 15..<20: token = emoji[rng.below(emoji.count)]; kind = nil
            default: token = words[rng.below(words.count)]; kind = nil
            }
            if let kind {
                spans.append(.init(location: text.utf16.count, length: token.utf16.count, kind: kind))
            }
            text += token
            if roll >= 20, rng.below(12) == 0 { text += "." }
        }
        return (text, spans)
    }

    private static let ratios: [Double] = [0.75, 1.0, 1.33, 1.5, 1.78]
    private static let names = [
        "Anna Petrova", "Lucas Martin", "Mei Tanaka", "Omar Haddad", "Sofia Rossi", "Jonas Berg",
        "Priya Nair", "Diego Alvarez", "Emma Wilson", "Kenji Sato", "Lea Novak", "Sam Okafor",
    ]
    private static let handles = ["anna", "lucas", "mei", "omar", "sofia", "jonas", "priya", "diego", "swiftdev", "ios_news"]
    private static let hashtags = ["swift", "ios", "photography", "travel", "coffee", "design", "opensource", "music"]
    private static let links = ["example.com/story", "swift.org/blog", "github.com/velocityui", "news.site/article/42"]
    private static let emoji = ["🎉", "😂", "🔥", "❤️", "👀", "🚀", "☕️", "🌧️", "👍🏽", "🇯🇵"]
    private static let words = [
        "the", "a", "today", "we", "finally", "shipped", "new", "release", "and", "it", "feels", "fast",
        "morning", "walk", "by", "the", "river", "with", "coffee", "light", "was", "perfect", "for",
        "photos", "this", "week", "learned", "something", "about", "layout", "text", "rendering",
        "scrolling", "on", "old", "phones", "is", "still", "hard", "but", "worth", "it", "thanks",
        "everyone", "who", "helped", "test", "build", "tomorrow", "maybe", "rain", "again", "city",
        "lights", "at", "night", "small", "things", "matter", "more", "than", "you", "think",
    ]
}

private struct PostRNG {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }

    mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
}
