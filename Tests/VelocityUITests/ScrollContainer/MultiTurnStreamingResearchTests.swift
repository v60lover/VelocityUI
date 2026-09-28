#if canImport(UIKit)
import XCTest
@testable import VelocityUI

/// Diagnostic witnesses for the multi-turn investigation, not acceptance tests for a fix.
@MainActor
final class MultiTurnStreamingResearchTests: XCTestCase {
    private struct Message: Identifiable, Sendable {
        let id: Int
        let revision: Int
    }

    private func pipeline(_ environment: RenderEnvironment) -> RenderPipeline {
        RenderPipeline(
            textPool: environment.textPool, layoutCache: environment.layoutCache,
            imageActor: environment.imageActor, frozenBitmapStore: environment.frozenBitmapStore,
            highlightRegistry: environment.highlightRegistry
        )
    }

    func testTextOnlyColdRevisionsRetainPixelsOutsideReportedBudget() async throws {
        let environment = RenderEnvironment()
        let pipeline = pipeline(environment)
        let range = WorkingRange(capacity: 4)
        var keys: [CacheKey] = []
        for revision in 0..<6 {
            let text = Array(repeating: "A text-only answer with retained raster memory.", count: 150).joined(separator: "\n")
            let table = flatten(VStackNode { TextNode(text + " revision \(revision)") }, itemID: 1)
            keys.append(CacheKey(layoutHash: table.layoutHash, width: 320))
            range.invalidateAll()
            await pipeline.onIndexBoundary(
                warmRange: 0..<1, leadingIndex: 0, workingRange: range,
                tables: [table], availableWidth: 320, scale: 3, invalidate: true
            )
            await pipeline.waitForCurrentPrefetch()
        }
        environment.frozenBitmapStore.evict(outside: [])
        range.invalidateAll()
        let images = keys.flatMap { environment.layoutCache.cachedEntry(for: $0)?.artifacts.map(\.image) ?? [] }
        let omitted = ImageOwnershipReport([ImageOwnerSnapshot(owner: "layoutCache", images: images)])
        let reported = environment.debugImageReport()
        print("MULTITURN_CACHE revisions=\(keys.count) retainedBytes=\(omitted.uniqueBytes) reportedBytes=\(reported.uniqueBytes)")
        XCTAssertEqual(images.count, 6)
        XCTAssertGreaterThan(omitted.uniqueBytes, 20 * 1024 * 1024)
        XCTAssertEqual(reported.uniqueBytes, 0, "Current report omits the retained LayoutCache images")
    }

    func testCodeBodyEvictionDoesNotRequestRasterRepair() async throws {
        let environment = RenderEnvironment()
        let pipeline = pipeline(environment)
        let range = WorkingRange(capacity: 4)
        let table = flatten(VStackNode {
            CodeBlockNode(language: "swift", rawCode: "let answer = 42", blockID: BlockID("code"))
        }, itemID: 1)
        await pipeline.onIndexBoundary(
            warmRange: 0..<1, leadingIndex: 0, workingRange: range,
            tables: [table], availableWidth: 320, scale: 3
        )
        await pipeline.waitForCurrentPrefetch()
        let fragments = try XCTUnwrap(range.entry(at: 0)?.fragments)
        let body = try XCTUnwrap(fragments.first {
            if case .text(let descriptor) = $0.content, case .body = descriptor.codeBlockRole { return true }
            return false
        })
        let key = BlockKey(itemID: 1, blockID: try XCTUnwrap(body.blockID))
        XCTAssertNotNil(environment.frozenBitmapStore.bitmap(for: key))
        environment.frozenBitmapStore.evict([key])
        let dispatcher = MediaDispatcher(
            imageActor: environment.imageActor, visibleBlockStore: environment.visibleBlockStore,
            frozenBitmapStore: environment.frozenBitmapStore,
            hotBlockRasterizerStore: environment.hotBlockRasterizerStore,
            contentDeliveryObserver: nil, rasterDiagnosticsObserver: nil
        )
        let result = dispatcher.buildSyncMap(for: fragments, table: table, ordinals: table.leafOrdinals(), scale: 3)
        print("MULTITURN_CODE missingBody=\(environment.frozenBitmapStore.bitmap(for: key) == nil) repairRequested=\(result.missingRaster)")
        XCTAssertNil(result.map[body.id])
        XCTAssertFalse(result.missingRaster, "Diagnostic witness: an evicted body is not reported as missing")
    }

    func testAddingSecondAnswerCachesWholePreviousTextAnswer() async throws {
        let environment = RenderEnvironment()
        let first = StreamingMarkdownController()
        let second = StreamingMarkdownController()
        let feed = FeedScrollView<Message>(environment: environment, frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        feed.cellBuilder = { message in (message.id == 1 ? first : second).documentNode() }
        first.append("First paragraph")
        feed.items = [Message(id: 1, revision: 0)]
        await settle(feed)
        for index in 1...35 {
            first.append("\n\nParagraph \(index): " + String(repeating: "text without external images. ", count: 12))
            feed.items = [Message(id: 1, revision: index)]
            feed.layoutSubviews()
        }
        let previousKey = CacheKey(layoutHash: feed.tables[0].layoutHash, width: 390)
        let before = environment.layoutCache.cachedEntry(for: previousKey)?.artifacts.count ?? 0
        second.append("Second answer")
        feed.items = [Message(id: 1, revision: 35), Message(id: 2, revision: 0)]
        await settle(feed)
        let currentKey = CacheKey(layoutHash: feed.tables[0].layoutHash, width: 390)
        let artifacts = try XCTUnwrap(environment.layoutCache.cachedEntry(for: currentKey)?.artifacts)
        let bytes = artifacts.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height }
        print("MULTITURN_TRANSITION beforeArtifacts=\(before) afterArtifacts=\(artifacts.count) retainedBytes=\(bytes) viewportHeight=844")
        XCTAssertEqual(before, 0)
        XCTAssertGreaterThan(artifacts.count, 30)
        await drainFeedWork(feed)
    }

    private func settle(_ feed: FeedScrollView<Message>) async {
        for _ in 0..<100 {
            feed.layoutSubviews()
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}
#endif
