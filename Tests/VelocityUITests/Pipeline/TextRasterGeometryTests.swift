// TextRasterGeometryTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@testable import VelocityUI

@MainActor
final class TextRasterGeometryTests: XCTestCase {
    private func pipeline(_ environment: RenderEnvironment) -> RenderPipeline {
        RenderPipeline(
            textPool: environment.textPool, layoutCache: environment.layoutCache,
            imageActor: environment.imageActor, frozenBitmapStore: environment.frozenBitmapStore,
            highlightRegistry: environment.highlightRegistry
        )
    }

    private func dispatcher(_ environment: RenderEnvironment) -> MediaDispatcher {
        MediaDispatcher(
            imageActor: environment.imageActor, visibleBlockStore: environment.visibleBlockStore,
            frozenBitmapStore: environment.frozenBitmapStore,
            hotBlockRasterizerStore: environment.hotBlockRasterizerStore,
            contentDeliveryObserver: nil, rasterDiagnosticsObserver: nil
        )
    }

    private func bitmap(width: Int, height: Int) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    func testSnapshotPromotionRetainsReplacementAndDeliversSelectedPixels() throws {
        let frozen = FrozenBitmapStore()
        let resident = VisibleBlockStore()
        let key = BlockKey(itemID: 1, blockID: BlockID("heading"))
        let selectedImage = try bitmap(width: 100, height: 30)
        let replacement = try bitmap(width: 200, height: 60)
        frozen.store(selectedImage, size: CGSize(width: 100, height: 30), cost: 12000, for: key)
        let selected = try XCTUnwrap(frozen.artifact(for: key))
        frozen.store(replacement, size: CGSize(width: 200, height: 60), cost: 48000, for: key)
        resident.promote(selected, for: key, from: frozen)
        XCTAssertTrue(resident.bitmap(for: key) === selectedImage)
        XCTAssertTrue(frozen.bitmap(for: key) === replacement)
        XCTAssertEqual(resident.currentByteTotal, selectedImage.bytesPerRow * selectedImage.height)
        XCTAssertEqual(frozen.currentByteTotal, 48000)
    }

    func testColdCacheReuseAndRepairPreserveCanvasOriginAndSelectionWrap() async throws {
        let environment = RenderEnvironment()
        let pipeline = pipeline(environment)
        let range = WorkingRange(capacity: 4)
        let content = "Title extended with enough words to wrap onto another line at a narrow width"
        var previousHeight: CGFloat = 0
        for configuration in [(CGFloat(320), CGFloat(16), CGFloat(2)), (160, 16, 2), (160, 24, 2), (160, 24, 3)] {
            let (width, fontSize, scale) = configuration
            let table = flatten(VStackNode {
                TextNode(content).font(VFontDescriptor(size: fontSize, weight: VFontDescriptor.boldWeight))
            }, itemID: 1)
            for pass in 0..<2 {
                range.invalidateAll()
                await pipeline.onIndexBoundary(
                    warmRange: 0..<1, leadingIndex: 0, workingRange: range,
                    tables: [table], availableWidth: width, scale: scale, invalidate: true
                )
                await pipeline.waitForCurrentPrefetch()
                let entry = try XCTUnwrap(range.entry(at: 0))
                let measured = extractFragments(table: table, layout: entry.layout)
                let fragment = try XCTUnwrap(entry.fragments.first)
                XCTAssertEqual(fragment.frame.origin, measured.first?.frame.origin)
                guard case .text(let descriptor) = fragment.content else { return XCTFail("Expected text") }
                XCTAssertEqual(textWrapWidth(descriptor, columnWidth: width), width)
                let session = TextSelectionSession(
                    itemIndex: 0, nodeIndex: fragment.id, descriptor: descriptor,
                    origin: fragment.frame.origin, wrapWidth: width, scale: scale,
                    formulaCache: nil, fontProvider: nil
                )
                XCTAssertTrue(session.begin(at: CGPoint(x: fragment.frame.minX + 2, y: fragment.frame.minY + 8)))
                session.extend(to: CGPoint(x: 1000, y: 1000))
                XCTAssertEqual(session.copiedText, content)
                XCTAssertGreaterThan(session.selectionRects.count, 1)
                XCTAssertEqual(session.selectionRects.first?.minX, fragment.frame.minX)
                let key = canonicalBlockKey(boxedItemID: table.itemID, fragment: fragment, logicalOrdinal: table.leafOrdinals()[fragment.id] ?? fragment.id)
                let image = try XCTUnwrap(environment.frozenBitmapStore.bitmap(for: key))
                XCTAssertEqual(textBitmapPointSize(image, scale: scale), fragment.frame.size)
                let result = dispatcher(environment).buildSyncMap(for: entry.fragments, table: table, ordinals: table.leafOrdinals(), scale: scale)
                XCTAssertFalse(result.missingRaster)
                XCTAssertTrue(result.map[fragment.id] === image)
                environment.visibleBlockStore.evict([key])
                environment.frozenBitmapStore.evict([key])
                let miss = dispatcher(environment).buildSyncMap(for: entry.fragments, table: table, ordinals: table.leafOrdinals(), scale: scale)
                XCTAssertTrue(miss.missingRaster)
                await pipeline.repairArtifacts(indices: [0], workingRange: range, tables: [table], availableWidth: width, scale: scale)
                let repaired = try XCTUnwrap(range.entry(at: 0))
                let restored = dispatcher(environment).buildSyncMap(for: repaired.fragments, table: table, ordinals: table.leafOrdinals(), scale: scale)
                XCTAssertFalse(restored.missingRaster)
                let repairedImage = try XCTUnwrap(restored.map[fragment.id])
                XCTAssertEqual(textBitmapPointSize(repairedImage, scale: scale), repaired.fragments.first?.frame.size)
                environment.visibleBlockStore.evict([key])
                if pass == 0 && width == 160 && fontSize == 16 { XCTAssertGreaterThan(fragment.frame.height, previousHeight) }
                previousHeight = fragment.frame.height
            }
        }
    }

    func testFrozenPixelsWithMatchingFalseMetadataAreRejected() async throws {
        let environment = RenderEnvironment()
        let pipeline = pipeline(environment)
        let range = WorkingRange(capacity: 4)
        let table = flatten(VStackNode { TextNode("Title extended") }, itemID: 1)
        await pipeline.onIndexBoundary(warmRange: 0..<1, leadingIndex: 0, workingRange: range, tables: [table], availableWidth: 320, scale: 3)
        await pipeline.waitForCurrentPrefetch()
        let fragments = try XCTUnwrap(range.entry(at: 0)?.fragments)
        let fragment = try XCTUnwrap(fragments.first)
        let key = canonicalBlockKey(boxedItemID: table.itemID, fragment: fragment, logicalOrdinal: table.leafOrdinals()[fragment.id] ?? fragment.id)
        let correct = try XCTUnwrap(environment.frozenBitmapStore.bitmap(for: key))
        let wrong = try bitmap(width: 1170, height: 300)
        environment.visibleBlockStore.store(wrong, size: fragment.frame.size, for: key)
        let fallback = dispatcher(environment).buildSyncMap(for: fragments, table: table, ordinals: table.leafOrdinals(), scale: 3)
        XCTAssertFalse(fallback.missingRaster)
        XCTAssertTrue(fallback.map[fragment.id] === correct)
        environment.visibleBlockStore.evict([key])
        environment.frozenBitmapStore.store(wrong, size: fragment.frame.size, cost: wrong.bytesPerRow * wrong.height, for: key)
        let result = dispatcher(environment).buildSyncMap(for: fragments, table: table, ordinals: table.leafOrdinals(), scale: 3)
        XCTAssertTrue(result.missingRaster)
        XCTAssertNil(result.map[fragment.id])
        XCTAssertNil(environment.visibleBlockStore.bitmap(for: key))
        await pipeline.repairArtifacts(indices: [0], workingRange: range, tables: [table], availableWidth: 320, scale: 3)
        let repaired = try XCTUnwrap(range.entry(at: 0)?.fragments)
        let delivered = dispatcher(environment).buildSyncMap(for: repaired, table: table, ordinals: table.leafOrdinals(), scale: 3)
        XCTAssertFalse(delivered.missingRaster)
        XCTAssertFalse(delivered.map[fragment.id] === wrong)
    }
}
#endif
