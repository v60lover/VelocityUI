#if canImport(UIKit)
import XCTest
import UIKit
import os
@testable import VelocityUI

/// Multi-turn retention witnesses and text geometry regression tests.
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

    func testAppendingAnswersPreservesOldGeometryWithoutColdRasterWork() async throws {
        let events = OSAllocatedUnfairLock<[RasterDiagnosticsEvent]>(initialState: [])
        let observer = RasterDiagnosticsObserver { event in
            events.withLock { $0.append(event) }
        }
        let environment = RenderEnvironment(rasterDiagnosticsObserver: observer)
        let first = StreamingMarkdownController()
        let second = StreamingMarkdownController()
        let third = StreamingMarkdownController()
        let feed = FeedScrollView<Message>(environment: environment, frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        feed.cellBuilder = { message in
            switch message.id {
            case 1: first.documentNode()
            case 2: second.documentNode()
            default: third.documentNode()
            }
        }
        first.append("First paragraph")
        feed.items = [Message(id: 1, revision: 0)]
        await settle(feed)
        for revision in 1...35 {
            first.append("\n\nParagraph \(revision): " + String(repeating: "text without external images. ", count: 12))
            feed.items = [Message(id: 1, revision: revision)]
            feed.layoutSubviews()
        }
        await settle(feed)
        await feed.pipeline.waitForCurrentPrefetch()
        let originalFrame = try XCTUnwrap(feed._debugResolvedFrame(at: 0))
        let originalFragments = feed._debugFragments(at: 0)
        XCTAssertGreaterThan(originalFragments.count, 30)
        let previousKey = CacheKey(layoutHash: feed.tables[0].layoutHash, width: 390)
        events.withLock { $0.removeAll() }

        second.append("Second answer")
        feed.items = [Message(id: 1, revision: 35), Message(id: 2, revision: 0)]
        await settle(feed)
        third.append("Third answer")
        feed.items.append(Message(id: 3, revision: 0))
        await settle(feed)

        let currentKey = CacheKey(layoutHash: feed.tables[0].layoutHash, width: 390)
        let afterArtifacts = environment.layoutCache.cachedEntry(for: currentKey)?.artifacts.count ?? 0
        let appendEvents = events.withLock { $0 }
        let oldLayoutResolutions = appendEvents.compactMap { event -> Bool? in
            guard case .layoutResolved(index: 0, recomputed: let recomputed) = event else { return nil }
            return recomputed
        }
        let oldRasterWork = appendEvents.contains { event in
            switch event {
            case .rasterWork(let key, _, _, _, _), .measureCalls(let key, _, _), .rasterMiss(let key, _, _, _):
                return key.itemID == AnyHashable(1)
            default:
                return false
            }
        }

        XCTAssertEqual(feed._debugResolvedFrame(at: 0), originalFrame,
            "Appending later messages must keep the old answer's committed frame")
        XCTAssertEqual(feed._debugFragments(at: 0).map(\.frame), originalFragments.map(\.frame),
            "Appending later messages must keep every old paragraph frame")
        XCTAssertTrue(oldLayoutResolutions.isEmpty,
            "An unchanged old answer must not be submitted for cold layout resolution")
        XCTAssertFalse(oldRasterWork,
            "Appending later answers must not cold-measure or rerasterize the old answer")
        XCTAssertLessThan(afterArtifacts, 5,
            "The old answer must not acquire a full set of cached raster artifacts")
        XCTAssertEqual(previousKey, currentKey)
        print("MULTITURN_APPEND oldParagraphs=\(originalFragments.count) cachedArtifacts=\(afterArtifacts) oldLayoutEvents=\(oldLayoutResolutions.count) oldRasterWork=\(oldRasterWork)")
        await drainFeedWork(feed)
    }

    func testReturningToOldAnswerRepairsOnlyViewportDemandAfterEviction() async throws {
        let events = OSAllocatedUnfairLock<[RasterDiagnosticsEvent]>(initialState: [])
        let observer = RasterDiagnosticsObserver { event in
            events.withLock { $0.append(event) }
        }
        let environment = RenderEnvironment(rasterDiagnosticsObserver: observer)
        let feed = FeedScrollView<Message>(environment: environment, frame: CGRect(x: 0, y: 0, width: 390, height: 240))
        feed.cellBuilder = { message in
            if message.id == 1 {
                VStackNode {
                    for paragraph in 0..<36 {
                        TextNode("Paragraph \(paragraph): " + String(repeating: "stable text content. ", count: 8))
                    }
                }
            } else {
                TextNode("Answer \(message.id)")
            }
        }
        feed.items = (1...3).map { Message(id: $0, revision: 0) }
        await settle(feed)

        let oldFrame = try XCTUnwrap(feed._debugResolvedFrame(at: 0))
        let oldFragments = feed._debugFragments(at: 0)
        XCTAssertGreaterThan(oldFragments.count, 30)
        let table = feed.tables[0]
        let ordinals = table.leafOrdinals()
        let oldKeys = Set(oldFragments.map {
            canonicalBlockKey(
                boxedItemID: table.itemID, fragment: $0,
                logicalOrdinal: ordinals[$0.id] ?? $0.id
            )
        })
        let oldRasterBytes = oldKeys.reduce(into: 0) { total, key in
            if let image = environment.visibleBlockStore.bitmap(for: key)
                ?? environment.frozenBitmapStore.bitmap(for: key) {
                total += image.bytesPerRow * image.height
            }
        }

        let finalFrame = try XCTUnwrap(feed._debugResolvedFrame(at: 2))
        feed.contentOffset = CGPoint(
            x: 0,
            y: max(oldFrame.maxY + 1, finalFrame.maxY - feed.bounds.height)
        )
        feed.layoutSubviews()
        await feed.pipeline.waitForCurrentPrefetch()
        XCTAssertLessThan(oldFrame.maxY, feed.contentOffset.y,
            "The old answer must be outside viewport demand before eviction")
        environment.visibleBlockStore.evict(oldKeys)
        environment.frozenBitmapStore.evict(oldKeys)
        XCTAssertTrue(oldKeys.allSatisfy {
            environment.visibleBlockStore.bitmap(for: $0) == nil
                && environment.frozenBitmapStore.bitmap(for: $0) == nil
        }, "Precondition: old paragraph pixels must be absent from both bitmap stores")

        events.withLock { $0.removeAll() }
        feed.contentOffset = .zero
        feed.layoutSubviews()
        await waitForHeading(feed)
        if let repair = feed._repairTask { await repair.value }
        await feed.pipeline.waitForCurrentPrefetch()
        feed.layoutSubviews()

        let demand = CGRect(x: 0, y: -feed.bounds.height, width: feed.bounds.width, height: feed.bounds.height * 3)
        let demandedKeys = Set(oldFragments.filter { $0.frame.intersects(demand) }.map {
            canonicalBlockKey(
                boxedItemID: table.itemID, fragment: $0,
                logicalOrdinal: ordinals[$0.id] ?? $0.id
            )
        })
        let repairKeys = events.withLock { recorded in
            recorded.reduce(into: Set<BlockKey>()) { keys, event in
                switch event {
                case .repairStarted(_, let candidates), .repairFinished(_, let candidates, _, _):
                    keys.formUnion(candidates.filter { $0.itemID == AnyHashable(1) })
                default:
                    break
                }
            }
        }
        let restoredKeys = Set(oldKeys.filter {
            environment.frozenBitmapStore.bitmap(for: $0) != nil
                || environment.visibleBlockStore.bitmap(for: $0) != nil
        })

        XCTAssertEqual(feed._debugResolvedFrame(at: 0), oldFrame,
            "Returning to the old answer must reuse its committed geometry")
        XCTAssertFalse(repairKeys.isEmpty, "Evicted visible paragraphs must request raster repair")
        XCTAssertTrue(repairKeys.isSubset(of: demandedKeys),
            "Repair candidates for the old answer must stay inside the one-screen prefetch demand")
        XCTAssertFalse(restoredKeys.isEmpty, "At least the returned viewport's missing paragraphs must be restored")
        XCTAssertTrue(restoredKeys.isSubset(of: demandedKeys),
            "Raster repair must not restore offscreen paragraphs outside viewport demand")
        XCTAssertNotNil(feed._debugPaintedBitmaps(at: 0)[oldFragments[0].id],
            "The returned answer must paint its first paragraph from repaired pixels")
        print("MULTITURN_RETURN oldRasterBytes=\(oldRasterBytes) evictedKeys=\(oldKeys.count) repairKeys=\(repairKeys.count) restoredKeys=\(restoredKeys.count) demandedKeys=\(demandedKeys.count)")
        await drainFeedWork(feed)
    }

    func testSecondAndThirdAnswersPreserveHeadingPixelsAndSelection() async throws {
        let environment = RenderEnvironment()
        let first = StreamingMarkdownController()
        let second = StreamingMarkdownController()
        let third = StreamingMarkdownController()
        let feed = FeedScrollView<Message>(environment: environment, frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        feed.cellBuilder = { message in
            switch message.id {
            case 1: first.documentNode()
            case 2: second.documentNode()
            default: third.documentNode()
            }
        }
        first.append("## Title")
        feed.items = [Message(id: 1, revision: 0)]
        await settle(feed)
        first.append(" extended")
        feed.items = [Message(id: 1, revision: 1)]
        feed.layoutSubviews()
        first.append("\n\nSome following text.")
        feed.items = [Message(id: 1, revision: 2)]
        await settle(feed)
        let sealedHeading = try headingSelection(feed)
        try assertPaintedHeading(feed)
        second.append("Second answer")
        feed.items.append(Message(id: 2, revision: 0))
        await settle(feed)
        let secondHeading = try headingSelection(feed)
        XCTAssertEqual(secondHeading, sealedHeading)
        try assertPaintedHeading(feed)
        third.append("Third answer")
        feed.items.append(Message(id: 3, revision: 0))
        await settle(feed)
        try assertPaintedHeading(feed)
        XCTAssertEqual(try headingSelection(feed), secondHeading)
        await drainFeedWork(feed)
    }

    func testHeadingEvictionAndScrollReturnRepairsRenderedPixelsAndSelection() async throws {
        let environment = RenderEnvironment()
        let feed = FeedScrollView<Message>(environment: environment, frame: CGRect(x: 0, y: 0, width: 390, height: 200))
        feed.cellBuilder = { message in
            VStackNode {
                TextNode(message.id == 1 ? "Title extended" : "Answer \(message.id)")
                TextNode(String(repeating: "A text-only answer with several lines of content.\n", count: 8))
            }
        }
        feed.items = (1...30).map { Message(id: $0, revision: 0) }
        await waitForHeading(feed)
        let original = try XCTUnwrap(feed._debugFragments(at: 0).first)
        let originalImage = try XCTUnwrap(feed._debugPaintedBitmaps(at: 0)[original.id])
        let originalSelection = try headingSelection(feed)
        try assertPaintedHeading(feed)
        let table = feed.tables[0]
        let key = canonicalBlockKey(
            boxedItemID: table.itemID, fragment: original,
            logicalOrdinal: table.leafOrdinals()[original.id] ?? original.id
        )
        feed.contentOffset = CGPoint(x: 0, y: 2000)
        feed.layoutSubviews()
        XCTAssertNil(feed.visibleCells[0], "Scrolling out must recycle the heading cell")
        await feed.pipeline.waitForCurrentPrefetch()
        environment.visibleBlockStore.evict([key])
        environment.frozenBitmapStore.evict([key])
        XCTAssertNil(environment.visibleBlockStore.bitmap(for: key))
        XCTAssertNil(environment.frozenBitmapStore.bitmap(for: key))
        XCTAssertNotNil(feed.workingRange.entry(at: 0), "The return must repair retained layout")
        let repairCount = feed._repairTaskSpawnCount
        feed.contentOffset = .zero
        feed.layoutSubviews()
        await waitForHeading(feed)
        XCTAssertGreaterThan(feed._repairTaskSpawnCount, repairCount)
        let restored = try XCTUnwrap(feed._debugFragments(at: 0).first)
        let repairedImage = try XCTUnwrap(feed._debugPaintedBitmaps(at: 0)[restored.id])
        XCTAssertFalse(repairedImage === originalImage, "Return must paint newly repaired pixels")
        XCTAssertEqual(restored.frame, original.frame)
        XCTAssertEqual(try headingSelection(feed), originalSelection)
        try assertPaintedHeading(feed)
        await drainFeedWork(feed)
    }

    private func waitForHeading(_ feed: FeedScrollView<Message>) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline {
            feed.layoutSubviews()
            await feed.pipeline.waitForCurrentPrefetch()
            if let repair = feed._repairTask { await repair.value }
            feed.layoutSubviews()
            if let fragment = feed._debugFragments(at: 0).first,
               feed._debugPaintedBitmaps(at: 0)[fragment.id] != nil { return }
            await Task.yield()
        }
        XCTFail("Heading did not commit and paint before the deadline")
    }

    private func headingSelection(_ feed: FeedScrollView<Message>) throws -> [CGRect] {
        let fragment = try XCTUnwrap(feed._debugFragments(at: 0).first)
        guard case .text(let descriptor) = fragment.content else {
            XCTFail("Heading must be text")
            return []
        }
        let session = TextSelectionSession(
            itemIndex: 0, nodeIndex: fragment.id, descriptor: descriptor,
            origin: fragment.frame.origin, wrapWidth: textWrapWidth(descriptor, columnWidth: 390),
            scale: max(1, feed.traitCollection.displayScale), formulaCache: nil, fontProvider: nil
        )
        XCTAssertTrue(session.begin(at: CGPoint(x: fragment.frame.minX + 2, y: fragment.frame.minY + 8)))
        session.extend(to: CGPoint(x: fragment.frame.maxX, y: fragment.frame.maxY))
        XCTAssertEqual(session.copiedText, "Title extended")
        return session.selectionRects
    }

    private func assertPaintedHeading(_ feed: FeedScrollView<Message>) throws {
        let fragment = try XCTUnwrap(feed._debugFragments(at: 0).first)
        let image = try XCTUnwrap(feed._debugPaintedBitmaps(at: 0)[fragment.id])
        let scale = max(1, feed.traitCollection.displayScale)
        XCTAssertEqual(CGFloat(image.width) / scale, fragment.frame.width, accuracy: 1 / scale)
        XCTAssertEqual(CGFloat(image.height) / scale, fragment.frame.height, accuracy: 1 / scale)
        let cell = try XCTUnwrap(feed.visibleCells[0])
        let identity = try XCTUnwrap(cell.layerIdentityByFragmentID[fragment.id])
        let layer = try XCTUnwrap(cell.sublayers[identity])
        XCTAssertEqual(layer.frame, fragment.frame, "Mounted text layer must use committed canvas geometry")
        print("TEXT_LAYER frame=\(layer.frame) bounds=\(layer.bounds) committed=\(fragment.frame) image=\(image.width)x\(image.height) children=\(layer.sublayers?.count ?? 0)")
        let output = UIGraphicsImageRenderer(size: layer.bounds.size, format: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.opaque = false
            return format
        }()).image { layer.render(in: $0.cgContext) }
        let painted = try XCTUnwrap(output.cgImage)
        print("TEXT_OUTPUT image=\(painted.width)x\(painted.height)")
        let naturalInk = try alphaBounds(image)
        let paintedInk = try alphaBounds(painted)
        XCTAssertEqual(paintedInk.width, naturalInk.width, accuracy: 2)
        XCTAssertEqual(paintedInk.height, naturalInk.height, accuracy: 2)
        XCTAssertEqual(paintedInk.minX, naturalInk.minX, accuracy: 2)
        XCTAssertEqual(paintedInk.minY, naturalInk.minY, accuracy: 2)
    }

    private func alphaBounds(_ image: CGImage) throws -> CGRect {
        let width = image.width, height = image.height
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 32 {
                minX = min(minX, x); minY = min(minY, y)
                maxX = max(maxX, x); maxY = max(maxY, y)
            }
        }
        XCTAssertGreaterThanOrEqual(maxX, minX, "Rendered heading must contain ink")
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    private func settle(_ feed: FeedScrollView<Message>) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline {
            feed.layoutSubviews()
            await feed.pipeline.waitForCurrentPrefetch()
            if let repair = feed._repairTask { await repair.value }
            feed.layoutSubviews()
            let committed = feed.items.indices.allSatisfy { !feed._debugFragments(at: $0).isEmpty }
            let painted = feed.visibleCells.keys.allSatisfy { index in
                let fragments = feed._debugFragments(at: index)
                return fragments.contains { feed._debugPaintedBitmaps(at: index)[$0.id] != nil }
            }
            if committed && painted && !feed.visibleCells.isEmpty { return }
            await Task.yield()
        }
        XCTFail("Feed did not commit and paint every answer before the deadline")
    }
}
#endif
