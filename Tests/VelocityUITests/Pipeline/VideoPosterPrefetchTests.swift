// VideoPosterPrefetchTests.swift

#if canImport(UIKit)
import XCTest
@testable import VelocityUI

/// A video row must have its poster cached before it mounts, or the cell shows an empty gray box
/// until the first frame is generated (VelocityUI-612l, seen on device as a flash on first show).
@MainActor
final class VideoPosterPrefetchTests: XCTestCase {

    private let width: CGFloat = 300
    private let scale: CGFloat = 2

    private func fixture(_ name: String) async throws -> URL {
        let url = try await VideoSpikeSupport.makeFixture(name: name, frames: 6)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func videoTable(_ url: URL, posterURL: URL? = nil, item: String) -> NodeTable {
        flatten(
            AsyncVideoNode(url: url, posterURL: posterURL, aspectRatio: 16.0 / 9, contentMode: .fill)
                .cornerRadius(12),
            itemID: item)
    }

    /// Runs one boundary batch over `tables` and waits for its prefetches.
    private func runBoundary(_ pipeline: RenderPipeline, tables: [NodeTable]) async -> WorkingRange {
        let range = WorkingRange()
        await pipeline.onIndexBoundary(
            warmRange: 0..<tables.count, leadingIndex: 0, workingRange: range, tables: tables,
            availableWidth: width, scale: scale)
        await pipeline.waitForCurrentPrefetch()
        return range
    }

    private func videoFragment(in range: WorkingRange, at index: Int) throws -> (Fragment, VideoDescriptor) {
        let entry = try XCTUnwrap(range.entry(at: index), "item \(index) was not laid out")
        for fragment in entry.fragments {
            if case .video(let video) = fragment.content { return (fragment, video) }
        }
        throw XCTSkip("no video fragment")
    }

    func testBoundaryPrefetchCachesTheGeneratedPosterBeforeMount() async throws {
        let url = try await fixture("prefetch-poster")
        let prep = VideoPreparationActor()
        let pipeline = RenderPipeline(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), imageActor: ImageActor(),
            highlightRegistry: HighlightRegistry(), videoPosterPrefetcher: prep.posterPrefetcher)
        let range = await runBoundary(pipeline, tables: [videoTable(url, item: "v0")])
        let (fragment, video) = try videoFragment(in: range, at: 0)
        let poster = prep.cachedPoster(
            for: url, targetSize: fragment.frame.size, scale: scale,
            contentMode: VContentMode(rawValue: video.contentMode) ?? .fit, cornerRadius: video.cornerRadius)
        XCTAssertNotNil(poster, "poster must be in the cache under the key the cell looks up at mount")
    }

    func testPosterURLVideoIsPrefetchedThroughImageActor() async throws {
        let url = try await fixture("prefetch-poster-url")
        let posterURL = URL(string: "https://img.example.com/poster.jpg")!
        let imageActor = ImageActor()
        await imageActor._testResetPrefetchedURLs()
        let pipeline = RenderPipeline(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), imageActor: imageActor,
            highlightRegistry: HighlightRegistry())
        _ = await runBoundary(pipeline, tables: [videoTable(url, posterURL: posterURL, item: "v1")])
        let requested = await imageActor._testGetPrefetchedURLs()
        XCTAssertTrue(requested.contains(posterURL), "posterURL was not requested ahead of mount")
    }

    func testConcurrentSameKeyPosterRequestsShareOneGeneration() async throws {
        let url = try await fixture("shared-poster")
        let prep = VideoPreparationActor()
        let size = CGSize(width: 40, height: 30)
        async let a = prep.poster(for: url, targetSize: size, scale: 1)
        async let b = prep.poster(for: url, targetSize: size, scale: 1)
        let (first, second) = await (a, b)
        let one = try XCTUnwrap(first)
        let two = try XCTUnwrap(second)
        XCTAssertTrue(one === two, "a prefetch and a mount-time fetch must not generate the frame twice")
    }
}
#endif
