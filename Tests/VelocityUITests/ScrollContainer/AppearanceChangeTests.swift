// AppearanceChangeTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class AppearanceChangeTests: XCTestCase {
    private struct Post: Identifiable, Sendable {
        let id: Int
        let liked: Bool
        var revision: Int = 0
    }

    private static let likedColor = VColorDescriptor(red: 0.1, green: 0.2, blue: 0.9, alpha: 1)

    private func makeFeed() -> FeedScrollView<Post> {
        let feed = FeedScrollView<Post>(
            environment: RenderEnvironment(),
            frame: CGRect(x: 0, y: 0, width: 390, height: 600),
            warmWindow: .items(ahead: 10, behind: 10)
        )
        feed.itemEquals = { $0.id == $1.id && $0.liked == $1.liked && $0.revision == $1.revision }
        feed.cellBuilder = { post in
            TextNode("Like this post", color: post.liked ? Self.likedColor : .primary)
        }
        return feed
    }

    /// Runs layout passes until `condition` holds; counts passes where `index` painted nothing.
    private func pump(
        _ feed: FeedScrollView<Post>, index: Int, until condition: () -> Bool
    ) async -> (met: Bool, blankPasses: Int) {
        var blankPasses = 0
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline {
            feed.layoutSubviews()
            if feed._debugPaintedBitmaps(at: index).isEmpty { blankPasses += 1 }
            if condition() { return (true, blankPasses) }
            await feed.pipeline.waitForCurrentPrefetch()
            await Task.yield()
        }
        return (false, blankPasses)
    }

    private func paintsBlue(_ feed: FeedScrollView<Post>, at index: Int) -> Bool {
        let bitmaps = feed._debugPaintedBitmaps(at: index)
        return !bitmaps.isEmpty && bitmaps.values.contains(where: Self.hasBlueInk)
    }

    private func paintsNeutral(_ feed: FeedScrollView<Post>, at index: Int) -> Bool {
        let bitmaps = feed._debugPaintedBitmaps(at: index)
        return !bitmaps.isEmpty && !bitmaps.values.contains(where: Self.hasBlueInk)
    }

    /// True when some opaque pixel is clearly blue, i.e. drawn with `likedColor`.
    private static func hasBlueInk(_ image: CGImage) -> Bool {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return false }
        for offset in stride(from: 0, to: pixels.count, by: 4) where pixels[offset + 3] > 200 {
            if Int(pixels[offset + 2]) - Int(pixels[offset]) > 80 { return true }
        }
        return false
    }

    private func textColor(_ feed: FeedScrollView<Post>, at index: Int) -> VColorDescriptor? {
        for fragment in feed._debugFragments(at: index) {
            if case .text(let descriptor) = fragment.content { return descriptor.color }
        }
        return nil
    }

    func testVisibleColorChangeRepaintsInPlaceWithoutBlankFrame() async throws {
        let feed = makeFeed()
        feed.items = [Post(id: 1, liked: false)]
        let painted = await pump(feed, index: 0) { paintsNeutral(feed, at: 0) }
        XCTAssertTrue(painted.met, "Precondition: the unliked text must be painted")
        let frameBefore = try XCTUnwrap(feed._debugResolvedFrame(at: 0))
        let cellBefore = feed._cellLayer(at: 0)

        feed.items = [Post(id: 1, liked: true, revision: 1)]
        let repainted = await pump(feed, index: 0) { paintsBlue(feed, at: 0) }

        XCTAssertTrue(repainted.met, "A color-only change must reach the painted pixels")
        XCTAssertEqual(textColor(feed, at: 0), Self.likedColor,
            "The committed fragment must carry the new color")
        XCTAssertEqual(repainted.blankPasses, 0,
            "The old pixels must stay painted until the new ones land")
        XCTAssertEqual(feed._debugResolvedFrame(at: 0), frameBefore,
            "A color-only change must not move or resize the cell")
        XCTAssertTrue(cellBefore === feed._cellLayer(at: 0), "The cell must be updated in place")
        await drainFeedWork(feed)
    }

    func testItemsSharingALayoutKeepTheirOwnColors() async {
        let feed = makeFeed()
        feed.items = [Post(id: 1, liked: false)]
        let first = await pump(feed, index: 0) { paintsNeutral(feed, at: 0) }
        XCTAssertTrue(first.met, "Precondition: the first item must be painted")

        // Same text, same layout hash, so the second item hits the first one's layout cache entry.
        feed.items = [Post(id: 1, liked: false), Post(id: 2, liked: true)]
        let second = await pump(feed, index: 1) { !feed._debugPaintedBitmaps(at: 1).isEmpty }

        XCTAssertTrue(second.met, "The second item must be painted")
        XCTAssertTrue(paintsBlue(feed, at: 1), "A layout cache hit must not reuse another color's pixels")
        XCTAssertEqual(textColor(feed, at: 1), Self.likedColor)
        XCTAssertTrue(paintsNeutral(feed, at: 0), "The first item keeps its own color")
        await drainFeedWork(feed)
    }
}
#endif
