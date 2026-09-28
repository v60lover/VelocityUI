// TextTileEndToEndTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@testable import VelocityUI

@MainActor
final class TextTileEndToEndTests: XCTestCase {
    private let width: CGFloat = 300
    private let scale: CGFloat = 2

    private func descriptor(_ content: String) -> TextDescriptor {
        TextDescriptor(
            content: content, font: VFontDescriptor(size: 15, weight: 0),
            color: VColorDescriptor(red: 0, green: 0, blue: 0, alpha: 1),
            lineLimit: nil, lineBreakMode: NSLineBreakMode.byWordWrapping.rawValue, runs: [],
            leadingBarColor: nil, leadingBarWidth: 0, leadingBarGap: 0, layoutHash: 0, appearanceHash: 0
        )
    }

    private var tallText: String { String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 260) }

    private func pixels(_ image: CGImage, rows: Range<Int>) -> Data? {
        let w = image.width
        guard let crop = image.cropping(to: CGRect(x: 0, y: rows.lowerBound, width: w, height: rows.count)),
              let ctx = CGContext(
                data: nil, width: w, height: rows.count, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: rows.count))
        return Data(bytes: ctx.data!, count: w * rows.count * 4)
    }

    func testGrid_isWidthIndependentAndWholePixelRows() throws {
        let grid = try XCTUnwrap(TextTileGrid(blockHeight: 2000, scale: 2))
        XCTAssertEqual(grid.pointHeight, 128)
        XCTAssertEqual(grid.pointHeight * grid.scale, 256)
        XCTAssertEqual(grid.count, 16)
        XCTAssertEqual(grid.bandHeight(ofTile: 15), 2000 - 15 * 128)
        XCTAssertNil(TextTileGrid(blockHeight: 400, scale: 2), "up to 4 tiles stays one image")
        XCTAssertNil(TextTileGrid(blockHeight: 2000, scale: 2.5), "fractional scale is not tiled")
        XCTAssertEqual(grid.tiles(intersecting: 130, 260), 1..<3)
    }

    func testBlockKey_tileKeysAreDistinct() {
        let key = BlockKey(itemID: "a", index: 0)
        XCTAssertNotEqual(key, key.tile(0))
        XCTAssertNotEqual(key.tile(0), key.tile(1))
        XCTAssertEqual(key.tile(2), key.tile(2))
        XCTAssertEqual(key.tile(2).wholeBlock, key)
    }

    func testColdTiles_matchWholeRenderAndStayOneTileTall() throws {
        let d = descriptor(tallText)
        let rasterizer = HotBlockRasterizer()
        let height = rasterizer.append(d, width: width, scale: scale).height
        let grid = try XCTUnwrap(TextTileGrid(blockHeight: height, scale: scale))
        XCTAssertGreaterThan(grid.count, 4)
        let size = CGSize(width: width, height: height)
        let whole = try XCTUnwrap(rasterizeText(d, layoutWidth: width, outputSize: size, scale: scale))
        let raster = try XCTUnwrap(rasterizeTextTiles(
            d, layoutWidth: width, outputSize: size, scale: scale, grid: grid, tileIndices: [1, 3], inkGuard: 2))
        XCTAssertEqual(raster.tiles.map(\.index), [1, 3], "only the demanded tiles are drawn")
        for (k, image) in raster.tiles {
            XCTAssertLessThanOrEqual(image.height, Int(grid.pointHeight * scale), "tile \(k) is at most one tile tall")
            let top = Int(CGFloat(k) * grid.pointHeight * scale)
            let expected = pixels(whole, rows: top..<(top + image.height))
            XCTAssertEqual(pixels(image, rows: 0..<image.height), expected, "tile \(k) pixels match the whole render")
        }
    }

    func testHotSeal_handsOverTilesWithoutComposing() throws {
        let rasterizer = HotBlockRasterizer()
        _ = rasterizer.append(descriptor(tallText), width: width, scale: scale)
        let sealed = try XCTUnwrap(rasterizer.sealedTiles())
        XCTAssertGreaterThan(sealed.tiles.count, 4)
        for image in sealed.tiles {
            XCTAssertLessThanOrEqual(image.height, Int(sealed.grid.pointHeight * scale))
        }
    }

    func testFrozenStore_giantParagraphTilesDoNotEvictNeighbours() throws {
        let store = FrozenBitmapStore(byteBudget: 10_000)
        let image = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }.cgImage)
        let small = (0..<3).map { BlockKey(itemID: "n\($0)", index: 0) }
        for key in small { store.store(image, size: CGSize(width: 1, height: 1), cost: 1_000, for: key) }
        let giant = BlockKey(itemID: "giant", index: 0)
        for k in 0..<20 { store.store(image, size: CGSize(width: 1, height: 1), cost: 1_000, for: giant.tile(k)) }
        for key in small { XCTAssertNotNil(store.bitmap(for: key), "neighbour \(key) survives") }
        XCTAssertNotNil(store.bitmap(for: giant.tile(19)), "the newest tile stays")
    }
}
#endif
