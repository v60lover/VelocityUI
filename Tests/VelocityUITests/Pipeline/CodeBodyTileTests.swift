// CodeBodyTileTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@testable import VelocityUI

/// A tall code body is cut into grid tiles: only demanded tiles are drawn, each one tile tall,
/// pixel-equal to the same rows of a whole-body raster, and never one huge bitmap.
@MainActor
final class CodeBodyTileTests: XCTestCase {
    private let scale: CGFloat = 2
    private let width: CGFloat = 390

    private func code(lines: Int) -> String {
        (0..<lines).map { "let value\($0) = compute(\($0), \"token\($0)\") // line \($0)" }.joined(separator: "\n")
    }

    private func bodyFragment(lines: Int) async throws -> (table: NodeTable, fragment: Fragment) {
        let table = flatten(
            VStackNode { CodeBlockNode(language: "swift", rawCode: code(lines: lines), blockID: BlockID("big")) },
            itemID: 1
        )
        let layout = await measureNode(table, nodeIndex: 0, width: width, textPool: TextMeasurementPool())
        let fragments = extractFragments(table: table, layout: layout)
        let body = try XCTUnwrap(fragments.first { MediaDispatcherFragment.isBody($0) })
        return (table, body)
    }

    private func draw(
        _ table: NodeTable, _ fragment: Fragment, demand: TextTileDemand, reusableFrom: FrozenBitmapStore? = nil,
        registry: HighlightRegistry = HighlightRegistry()
    ) -> (artifacts: [TextBitmapArtifact], retokenized: Int) {
        let result = rasterizeTextArtifacts(
            table: table, fragments: [fragment], layoutWidth: width, scale: scale,
            highlightRegistry: registry, themeSnapshot: registry.themeSnapshot,
            reusableFrom: reusableFrom, tileDemand: demand
        )
        return (result.artifacts, result.codeBodyRetokenizeCount)
    }

    private func pixels(_ image: CGImage, rows: Range<Int>, columns: Int) -> Data? {
        guard let crop = image.cropping(to: CGRect(x: 0, y: rows.lowerBound, width: columns, height: rows.count)),
              let ctx = CGContext(
                data: nil, width: columns, height: rows.count, bitsPerComponent: 8, bytesPerRow: columns * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: columns, height: rows.count))
        return Data(bytes: ctx.data!, count: columns * rows.count * 4)
    }

    func testTallBody_drawsOnlyDemandedTiles_eachOneTileTall() async throws {
        let (table, body) = try await bodyFragment(lines: 200)
        let grid = try XCTUnwrap(TextTileGrid(blockHeight: body.frame.height, scale: scale))
        XCTAssertGreaterThan(grid.count, 8)
        let out = draw(table, body, demand: .tiles([body.id: [2, 5]]))
        XCTAssertEqual(out.artifacts.compactMap(\.tile?.index).sorted(), [2, 5])
        XCTAssertEqual(out.retokenized, 1, "one tokenize serves every demanded tile")
        let identity = CodeBodyRasterIdentity(themeGeneration: 0, scale: scale)
        for artifact in out.artifacts {
            XCTAssertLessThanOrEqual(artifact.image.height, Int(grid.pointHeight * scale))
            XCTAssertEqual(artifact.codeBodyIdentity, identity)
            XCTAssertEqual(artifact.storageKey, artifact.key.tile(artifact.tile!.index))
        }
    }

    func testLeadingDemand_drawsTileZeroOnly() async throws {
        let (table, body) = try await bodyFragment(lines: 200)
        let out = draw(table, body, demand: .leading)
        XCTAssertEqual(out.artifacts.compactMap(\.tile?.index), [0])
    }

    func testTiles_matchWholeBodyRaster() async throws {
        let (table, body) = try await bodyFragment(lines: 120)
        let grid = try XCTUnwrap(TextTileGrid(blockHeight: body.frame.height, scale: scale))
        guard case .text(let descriptor) = body.content, case .body(let chrome) = descriptor.codeBlockRole else {
            return XCTFail("expected a code body")
        }
        let registry = HighlightRegistry()
        let lines = descriptor.content.components(separatedBy: "\n")[...]
        let runs = TreeSitterHighlighter().colorRuns(
            for: lines, grammar: registry.grammar(for: LanguageID(fenceInfo: chrome.language)), theme: registry.themeSnapshot.theme)
        let whole = try XCTUnwrap(rasterizeCodeBlockSync(
            lines: lines, colorRuns: runs, font: descriptor.font, theme: registry.themeSnapshot.theme, scale: scale
        ) { d, w in TextMeasurementContext().measure(d, width: w) }.image)
        let out = draw(table, body, demand: .tiles([body.id: [1, 3]]), registry: registry)
        XCTAssertEqual(out.artifacts.count, 2)
        for artifact in out.artifacts {
            let k = artifact.tile!.index
            let top = Int(CGFloat(k) * grid.pointHeight * scale)
            XCTAssertLessThanOrEqual(abs(artifact.image.width - whole.width), 1, "same canvas width")
            let columns = min(artifact.image.width, whole.width)
            XCTAssertEqual(
                pixels(artifact.image, rows: 0..<artifact.image.height, columns: columns),
                pixels(whole, rows: top..<(top + artifact.image.height), columns: columns),
                "tile \(k) equals the same rows of the whole raster")
        }
    }

    func testStoredTilesWithSameIdentityAreNotRedrawn() async throws {
        let (table, body) = try await bodyFragment(lines: 200)
        let store = FrozenBitmapStore()
        let registry = HighlightRegistry()
        let first = draw(table, body, demand: .tiles([body.id: [1, 2]]), reusableFrom: store, registry: registry)
        for a in first.artifacts {
            store.store(a.image, size: a.size, cost: a.image.bytesPerRow * a.image.height, for: a.storageKey, codeBodyIdentity: a.codeBodyIdentity)
        }
        let again = draw(table, body, demand: .tiles([body.id: [1, 2, 3]]), reusableFrom: store, registry: registry)
        XCTAssertEqual(again.artifacts.compactMap(\.tile?.index), [3], "stored tiles are reused")
        registry.setActiveTheme(.defaultDark)
        let themed = draw(table, body, demand: .tiles([body.id: [1]]), reusableFrom: store, registry: registry)
        XCTAssertEqual(themed.artifacts.compactMap(\.tile?.index), [1], "a new theme generation redraws")
    }

    func testShortBody_staysOneImage() async throws {
        let (table, body) = try await bodyFragment(lines: 8)
        let out = draw(table, body, demand: .leading)
        XCTAssertEqual(out.artifacts.count, 1)
        XCTAssertNil(out.artifacts[0].tile)
    }
}

private enum MediaDispatcherFragment {
    static func isBody(_ fragment: Fragment) -> Bool {
        guard case .text(let d) = fragment.content, case .body = d.codeBlockRole else { return false }
        return true
    }
}
#endif
