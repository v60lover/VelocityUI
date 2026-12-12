// ShelfFeedPrewarmTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

/// Serves a 2x2 JPEG synchronously for any URL.
private final class PrewarmImageProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func startLoading() {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2), format: fmt)
            .jpegData(withCompressionQuality: 0.9) { ctx in
                UIColor.systemBlue.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
            }
        let resp = URLResponse(url: request.url!, mimeType: "image/jpeg", expectedContentLength: data.count, textEncodingName: nil)
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// A shelf further down the feed is warmed (cards measured, images requested) as early as the
/// feed warms its own items, not only when it is about to scroll on screen.
@MainActor
final class ShelfFeedPrewarmTests: XCTestCase {
    private struct Row: Identifiable, Equatable, Sendable { let id: Int }
    private static let shelfRow = 6
    private static let host = "shelf-prewarm.example.com"

    private func makeFeed() -> FeedScrollView<Row> {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [PrewarmImageProtocol.self]
        let feed = FeedScrollView<Row>(
            environment: RenderEnvironment(session: URLSession(configuration: cfg)),
            frame: CGRect(x: 0, y: 0, width: 390, height: 800),
            warmWindow: .items(ahead: 10, behind: 4),
            estimatedItemHeight: 300
        )
        let body = (1...60).map { "word\($0)" }.joined(separator: " ")
        feed.cellBuilder = { row in
            if row.id == Self.shelfRow {
                return ShelfNode(items: Array(0..<20), id: \.self) { card in
                    AsyncImageNode(url: URL(string: "https://\(Self.host)/\(card).jpg")!, aspectRatio: 1)
                }.shelfHeight(140).cardWidth(140)
            }
            return VStackNode(alignment: .leading, spacing: 8) { TextNode(body) }.padding(16).frame(height: 300)
        }
        return feed
    }

    private func shelfRequests(_ feed: FeedScrollView<Row>) async -> Int {
        await feed.environment.imageActor._testGetPrefetchedURLs().filter { $0.host == Self.host }.count
    }

    func testShelfCardsAreRequestedAScreenBeforeTheShelfIsVisible() async throws {
        let feed = makeFeed()
        feed.items = (0..<20).map { Row(id: $0) }
        var distanceAtFirstRequest: CGFloat?
        var offset: CGFloat = 0
        while offset < 2400, distanceAtFirstRequest == nil {
            feed.contentOffset.y = offset
            feed.layoutSubviews()
            await feed.pipeline.waitForCurrentPrefetch()
            for _ in 0..<50 { await Task.yield() }
            feed.layoutSubviews()
            if await shelfRequests(feed) > 0, Self.shelfRow < feed.resolvedFrames.count {
                distanceAtFirstRequest = feed.resolvedFrames[Self.shelfRow].minY - (offset + feed.bounds.height)
            }
            offset += 40
        }
        let distance = try XCTUnwrap(distanceAtFirstRequest, "the shelf's cards are never requested")
        XCTAssertGreaterThanOrEqual(distance, feed.bounds.height,
            "cards must be requested at least a screen before the shelf scrolls in (was \(Int(distance))pt)")
    }
}
#endif
