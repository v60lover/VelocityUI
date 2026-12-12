// TextureImageRoundingTests.swift

import XCTest
@testable import BenchmarkHost

final class TextureImageRoundingTests: XCTestCase {

    private func image(_ size: CGSize, scale: CGFloat = 1) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }

    func testOutputKeepsSourceScaleInsteadOfScreenScale() {
        let source = image(CGSize(width: 800, height: 600))
        let out = TextureImageRounding.roundedCrop(source, to: CGSize(width: 200, height: 150), cornerRadius: 8)
        XCTAssertEqual(out.scale, 1)
        XCTAssertEqual(out.cgImage?.width, 800, "an 800 px photo must stay 800 px, not 2400 px at screen scale")
        XCTAssertEqual(out.cgImage?.height, 600)
    }

    func testCropsToTheNodeShape() {
        let source = image(CGSize(width: 800, height: 600))
        let out = TextureImageRounding.roundedCrop(source, to: CGSize(width: 100, height: 100), cornerRadius: 8)
        XCTAssertEqual(out.size, CGSize(width: 600, height: 600), "aspect fill: the visible square of a 4:3 photo")
    }

    func testCornerIsTransparentAndCentreIsOpaque() throws {
        let source = image(CGSize(width: 400, height: 400))
        let out = TextureImageRounding.roundedCrop(source, to: CGSize(width: 100, height: 100), cornerRadius: 10)
        let cg = try XCTUnwrap(out.cgImage)
        var pixels = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let ctx = try XCTUnwrap(CGContext(data: &pixels, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                          bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[(y * cg.width + x) * 4 + 3] }
        XCTAssertEqual(alpha(0, 0), 0, "radius 10 pt on a 100 pt node is 40 px here: the corner pixel is cut")
        XCTAssertEqual(alpha(200, 200), 255)
    }

    func testZeroSizedNodeLeavesImageUntouched() {
        let source = image(CGSize(width: 10, height: 10))
        XCTAssertTrue(TextureImageRounding.roundedCrop(source, to: .zero, cornerRadius: 8) === source)
    }
}
