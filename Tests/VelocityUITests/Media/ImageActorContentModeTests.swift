// ImageActorContentModeTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
import CoreGraphics
@_spi(Diagnostics) @testable import VelocityUI

/// Pixel-level checks that decode maps a non-square source into its slot without squashing.
/// Source is 200x100: columns 0..<50 and 150..<200 green, the middle 100 columns red.
final class ImageActorContentModeTests: XCTestCase {
    private var tempURLs: [URL] = []

    override func tearDown() {
        tempURLs.forEach { try? FileManager.default.removeItem(at: $0) }
        tempURLs = []
        super.tearDown()
    }

    private func makeStripedPNG(width: Int, height: Int, edge: Int) throws -> URL {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let data = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: fmt).pngData { ctx in
            UIColor.green.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            UIColor.red.setFill()
            ctx.fill(CGRect(x: edge, y: 0, width: width - 2 * edge, height: height))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        try data.write(to: url)
        tempURLs.append(url)
        return url
    }

    private struct Pixel { let r, g, b, a: UInt8 }

    private func pixel(_ image: CGImage, x: Int, y: Int) -> Pixel {
        var buf = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(
            data: &buf, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.translateBy(x: CGFloat(-x), y: CGFloat(y - image.height + 1))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Pixel(r: buf[0], g: buf[1], b: buf[2], a: buf[3])
    }

    private func isRed(_ p: Pixel) -> Bool { p.r > 200 && p.g < 60 && p.a > 200 }
    private func isGreen(_ p: Pixel) -> Bool { p.g > 200 && p.r < 60 && p.a > 200 }

    func testMatchingRatioIsNotDistorted() async throws {
        let url = try makeStripedPNG(width: 200, height: 100, edge: 50)
        guard let image = await ImageActor().image(
            for: url, targetSize: CGSize(width: 100, height: 50), cornerRadius: 0, scale: 1
        ) else { return XCTFail("decode returned nil") }
        XCTAssertEqual(image.width, 100)
        XCTAssertEqual(image.height, 50)
        XCTAssertTrue(isGreen(pixel(image, x: 10, y: 25)))
        XCTAssertTrue(isRed(pixel(image, x: 50, y: 25)))
        XCTAssertTrue(isGreen(pixel(image, x: 90, y: 25)))
    }

    func testFitIntoSquareSlotKeepsAspectAndLetterboxes() async throws {
        let url = try makeStripedPNG(width: 200, height: 100, edge: 50)
        guard let image = await ImageActor().image(
            for: url, targetSize: CGSize(width: 100, height: 100), cornerRadius: 0, scale: 1
        ) else { return XCTFail("decode returned nil") }
        XCTAssertEqual(image.width, 100)
        XCTAssertEqual(image.height, 100)
        // Squashed output would be opaque at y == 5; aspect-fit leaves the top 25 rows empty.
        XCTAssertEqual(pixel(image, x: 50, y: 5).a, 0, "letterbox band must be transparent")
        XCTAssertEqual(pixel(image, x: 50, y: 95).a, 0, "letterbox band must be transparent")
        XCTAssertTrue(isGreen(pixel(image, x: 10, y: 50)))
        XCTAssertTrue(isRed(pixel(image, x: 50, y: 50)))
        XCTAssertTrue(isGreen(pixel(image, x: 90, y: 50)))
    }

    func testFillIntoSquareSlotCropsCentred() async throws {
        let url = try makeStripedPNG(width: 200, height: 100, edge: 50)
        guard let image = await ImageActor().image(
            for: url, targetSize: CGSize(width: 100, height: 100), contentMode: .fill,
            cornerRadius: 0, scale: 1
        ) else { return XCTFail("decode returned nil") }
        XCTAssertEqual(image.width, 100)
        XCTAssertEqual(image.height, 100)
        // Centred crop of the middle 100x100 source columns: all red, no green edges.
        for (x, y) in [(2, 50), (50, 2), (50, 97), (97, 50), (50, 50)] {
            XCTAssertTrue(isRed(pixel(image, x: x, y: y)), "pixel (\(x),\(y)) must be red under aspect-fill")
        }
    }

    func testFillIntoTallSlotCropsHorizontally() async throws {
        let url = try makeStripedPNG(width: 200, height: 100, edge: 50)
        guard let image = await ImageActor().image(
            for: url, targetSize: CGSize(width: 50, height: 100), contentMode: .fill,
            cornerRadius: 0, scale: 1
        ) else { return XCTFail("decode returned nil") }
        XCTAssertEqual(image.width, 50)
        XCTAssertEqual(image.height, 100)
        XCTAssertTrue(isRed(pixel(image, x: 2, y: 50)))
        XCTAssertTrue(isRed(pixel(image, x: 47, y: 50)))
    }

    func testContentModeIsPartOfCacheKey() async throws {
        let url = try makeStripedPNG(width: 200, height: 100, edge: 50)
        let actor = ImageActor()
        let size = CGSize(width: 100, height: 100)
        guard let fit = await actor.image(for: url, targetSize: size, cornerRadius: 0, scale: 1) else { return XCTFail("decode returned nil") }
        guard let fill = await actor.image(for: url, targetSize: size, contentMode: .fill, cornerRadius: 0, scale: 1) else { return XCTFail("decode returned nil") }
        XCTAssertEqual(pixel(fit, x: 50, y: 5).a, 0)
        XCTAssertGreaterThan(pixel(fill, x: 50, y: 5).a, 200)
        XCTAssertNotNil(actor.cachedImage(for: url, targetSize: size, contentMode: .fill, cornerRadius: 0, scale: 1))
    }
}
#endif
