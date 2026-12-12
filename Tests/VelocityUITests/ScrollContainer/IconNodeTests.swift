// IconNodeTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class IconNodeTests: XCTestCase {
    private struct Post: Identifiable, Sendable {
        let id: Int
        let liked: Bool
        var withPhoto = false
    }

    private static let red = VColorDescriptor(red: 0.95, green: 0.1, blue: 0.1, alpha: 1)
    private static let blue = VColorDescriptor(red: 0.1, green: 0.1, blue: 0.95, alpha: 1)
    private static let photoURL = URL(string: "https://example.invalid/photo.jpg")!

    private static func heart(_ liked: Bool) -> IconNode {
        IconNode(systemName: liked ? "heart.fill" : "heart", size: 24, tint: liked ? red : blue)
    }

    private func makeFeed() -> FeedScrollView<Post> {
        let feed = FeedScrollView<Post>(
            environment: RenderEnvironment(),
            frame: CGRect(x: 0, y: 0, width: 390, height: 600),
            warmWindow: .items(ahead: 10, behind: 10)
        )
        feed.itemEquals = { $0.id == $1.id && $0.liked == $1.liked && $0.withPhoto == $1.withPhoto }
        feed.cellBuilder = { post in
            VStackNode {
                if post.withPhoto { AsyncImageNode(url: Self.photoURL, aspectRatio: 1) }
                HStackNode {
                    TextNode("Like")
                    Self.heart(post.liked).action("like")
                }
            }
        }
        return feed
    }

    private func pump(_ feed: FeedScrollView<Post>, until condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline {
            feed.layoutSubviews()
            if condition() { return true }
            await feed.pipeline.waitForCurrentPrefetch()
            await Task.yield()
        }
        return false
    }

    private func iconFragment(_ feed: FeedScrollView<Post>) -> Fragment? {
        feed._debugFragments(at: 0).first { if case .icon = $0.content { true } else { false } }
    }

    /// The icon's pixels. `id` (the node index) is stable, so it still finds the layer while the
    /// working-range slot is being re-committed.
    private func iconBitmap(_ feed: FeedScrollView<Post>, id: Int? = nil) -> CGImage? {
        guard let id = id ?? iconFragment(feed)?.id else { return nil }
        return feed._debugPaintedBitmaps(at: 0)[id]
    }

    /// Dominant opaque ink: +1 red, -1 blue, 0 none.
    private static func ink(_ image: CGImage) -> Int {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var red = 0, blue = 0
        for offset in stride(from: 0, to: pixels.count, by: 4) where pixels[offset + 3] > 200 {
            let delta = Int(pixels[offset]) - Int(pixels[offset + 2])
            if delta > 80 { red += 1 } else if delta < -80 { blue += 1 }
        }
        return red > blue ? 1 : (blue > red ? -1 : 0)
    }

    func testGlyphAndTintChangesAreAppearanceOnly() {
        let before = flatten(HStackNode { TextNode("Like"); Self.heart(false) }, itemID: "a")
        let after = flatten(HStackNode { TextNode("Like"); Self.heart(true) }, itemID: "a")
        XCTAssertEqual(classify(before, after, dimensionCache: nil), .appearance,
            "A glyph or tint swap must never re-measure the cell")

        let resized = flatten(HStackNode { TextNode("Like"); IconNode(systemName: "heart", size: 32) }, itemID: "a")
        XCTAssertEqual(classify(before, resized, dimensionCache: nil), .layout)
    }

    func testRasterIsCachedBGRAAtDisplayScale() throws {
        let cache = IconRasterCache()
        let descriptor = Self.heart(true).descriptor
        let first = try XCTUnwrap(cache.raster(for: descriptor, scale: 3))
        XCTAssertEqual(first.width, 72)
        XCTAssertEqual(first.height, 72)
        XCTAssertEqual(first.alphaInfo, .premultipliedFirst)
        XCTAssertEqual(first.bitmapInfo.intersection(.byteOrderMask), .byteOrder32Little)
        XCTAssertEqual(Self.ink(first), 1, "The tint must be applied in the raster")
        XCTAssertTrue(cache.raster(for: descriptor, scale: 3) === first, "A second lookup must be a cache hit")
        XCTAssertNil(cache.raster(for: IconNode(systemName: "no.such.symbol.xyz", size: 24).descriptor, scale: 3))
    }

    func testToggleRepaintsTheIconInTheSameUpdatePass() async throws {
        let feed = makeFeed()
        feed.items = [Post(id: 1, liked: false)]
        let painted = await pump(feed) { iconBitmap(feed).map(Self.ink) == -1 }
        XCTAssertTrue(painted, "Precondition: the unliked blue heart must be painted")
        let fragment = try XCTUnwrap(iconFragment(feed))
        XCTAssertEqual(fragment.frame.size, CGSize(width: 24, height: 24), "The icon is a fixed 24pt box")
        let cellBefore = feed._cellLayer(at: 0)

        feed.items = [Post(id: 1, liked: true)]
        feed.layoutSubviews()

        let toggled = try XCTUnwrap(iconBitmap(feed, id: fragment.id), "The icon layer must stay painted")
        XCTAssertEqual(Self.ink(toggled), 1, "The red heart must show in the same layout pass, before any async work runs")
        XCTAssertTrue(cellBefore === feed._cellLayer(at: 0), "The cell must be updated in place")

        let committed = await pump(feed) {
            if case .icon(let d) = iconFragment(feed)?.content { d.tint == Self.red } else { false }
        }
        XCTAssertTrue(committed, "The pipeline must re-commit the liked icon")
        XCTAssertEqual(iconBitmap(feed).map(Self.ink), 1, "The re-commit must keep the red heart")
        await drainFeedWork(feed)
    }

    func testTapRightAfterAToggleStillHitsTheIcon() async throws {
        let feed = makeFeed()
        var taps: [ActionID] = []
        var cellTaps = 0
        feed.onNodeTap = { _, action, _ in taps.append(action) }
        feed.onTap = { _, _ in cellTaps += 1 }
        feed.items = [Post(id: 1, liked: false)]
        let painted = await pump(feed) { iconBitmap(feed) != nil }
        XCTAssertTrue(painted, "Precondition: the icon must be painted")
        let cellFrame = try XCTUnwrap(feed._debugResolvedFrame(at: 0))
        let iconFrame = try XCTUnwrap(iconFragment(feed)?.frame)
        let point = CGPoint(x: cellFrame.minX + iconFrame.midX, y: cellFrame.minY + iconFrame.midY)

        feed.handleTap(at: point)
        feed.items = [Post(id: 1, liked: true)]
        feed.layoutSubviews()
        // The appearance change is still waiting for the pipeline to re-commit the cell.
        feed.handleTap(at: point)

        XCTAssertEqual(taps, [ActionID("like"), ActionID("like")],
            "A tap while the toggled cell is re-committing must still reach the icon")
        XCTAssertEqual(cellTaps, 0, "The tap must not fall through to the whole cell")
        await drainFeedWork(feed)
    }

    func testIconToggleDoesNotRestartOtherMediaFetches() async {
        let feed = makeFeed()
        feed.items = [Post(id: 1, liked: false, withPhoto: true)]
        let mounted = await pump(feed) { iconBitmap(feed) != nil && !feed._debugMediaHandles(at: 0).isEmpty }
        XCTAssertTrue(mounted, "Precondition: the cell must be mounted with a photo fetch")
        // Held strongly, so a freed handle's address can't be reused by a respawned one.
        let fetchesBefore = feed._debugMediaHandles(at: 0)
        let iconID = iconFragment(feed)?.id

        feed.items = [Post(id: 1, liked: true, withPhoto: true)]
        feed.layoutSubviews()

        let fetchesAfter = feed._debugMediaHandles(at: 0)
        XCTAssertEqual(fetchesAfter.count, fetchesBefore.count)
        XCTAssertTrue(zip(fetchesAfter, fetchesBefore).allSatisfy { $0 === $1 },
            "An icon toggle must not cancel and re-spawn the photo fetch")
        XCTAssertEqual(iconBitmap(feed, id: iconID).map(Self.ink), 1)
        await drainFeedWork(feed)
    }
}
#endif
