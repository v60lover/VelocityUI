// MastodonAPI.swift

import Foundation

/// Read-only Mastodon client for endpoints that need no login: trending posts, trending tags,
/// hashtag search and hashtag timelines.
struct MastodonAPI: Sendable {
    let instance: URL
    let session: URLSession

    init(instance: URL = URL(string: "https://mastodon.social")!, session: URLSession = .shared) {
        self.instance = instance
        self.session = session
    }

    /// Trending posts. Paged by `offset` (the number of posts already loaded).
    func trendingStatuses(offset: Int, limit: Int = 20) async throws -> [Status] {
        try await get("api/v1/trends/statuses", query: ["offset": "\(offset)", "limit": "\(limit)"])
    }

    /// Posts tagged `tag`, newest first. Paged by `maxID` (the id of the oldest post loaded).
    func tagTimeline(_ tag: String, maxID: String?, limit: Int = 20) async throws -> [Status] {
        var query = ["limit": "\(limit)"]
        if let maxID { query["max_id"] = maxID }
        return try await get("api/v1/timelines/tag/\(tag)", query: query)
    }

    func trendingTags(limit: Int = 10) async throws -> [TrendingTag] {
        try await get("api/v1/trends/tags", query: ["limit": "\(limit)"])
    }

    /// Hashtags matching `query`. Works without login on mastodon.social.
    func searchTags(_ query: String, limit: Int = 20) async throws -> [TrendingTag] {
        struct Results: Decodable { let hashtags: [TrendingTag] }
        let results: Results = try await get(
            "api/v2/search", query: ["q": query, "type": "hashtags", "limit": "\(limit)"])
        return results.hashtags
    }

    private func get<T: Decodable>(_ path: String, query: [String: String]) async throws -> T {
        var components = URLComponents(url: instance.appending(path: path), resolvingAgainstBaseURL: false)!
        components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        let (data, response) = try await session.data(from: components.url!)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return try Self.decoder.decode(T.self, from: data)
    }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let string = try decoder.singleValueContainer().decode(String.self)
            let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
            if let date = try? fractional.parse(string) { return date }
            return try Date.ISO8601FormatStyle().parse(string)
        }
        return decoder
    }()
}
