// TextDecorationRenderingTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

/// A text row's leading bar and rule are drawn into its own raster (no extra CALayer), and a
/// rule row spans the full proposed width.
final class TextDecorationRenderingTests: XCTestCase {
    private let barColor = VColorDescriptor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
    private let ruleColor = VColorDescriptor(red: 0.8, green: 0.2, blue: 0.2, alpha: 1)

    private func descriptor(
        _ content: String, barColor: VColorDescriptor? = nil, ruleColor: VColorDescriptor? = nil
    ) -> TextDescriptor {
        TextDescriptor(
            content: content, font: .body, color: .primary, lineLimit: nil,
            lineBreakMode: VLineBreakMode.byWordWrapping.rawValue,
            leadingBarColor: barColor, leadingBarWidth: barColor == nil ? 0 : 3,
            leadingBarGap: barColor == nil ? 0 : 8, ruleColor: ruleColor,
            layoutHash: 1, appearanceHash: 1
        )
    }

    func testLeadingBar_IsPaintedInTheReservedLeftColumn() throws {
        let quote = descriptor("quoted text", barColor: barColor)
        let ctx = TextMeasurementContext()
        let size = ctx.measure(quote, width: 400)
        let image = try XCTUnwrap(rasterizeText(quote, layoutWidth: 400, outputSize: size, scale: 1))
        let pixel = try XCTUnwrap(pixelColor(in: image, x: 1, y: 2), "the bar column must be painted")
        XCTAssertEqual(pixel.alpha, 1, accuracy: 0.05)
        XCTAssertEqual(pixel.red, barColor.red, accuracy: 0.05)
        XCTAssertEqual(pixel.green, barColor.green, accuracy: 0.05)
        XCTAssertEqual(pixel.blue, barColor.blue, accuracy: 0.05)

        let plain = descriptor("quoted text")
        let plainImage = try XCTUnwrap(rasterizeText(plain, layoutWidth: 400, outputSize: ctx.measure(plain, width: 400), scale: 1))
        let plainPixel = pixelColor(in: plainImage, x: 1, y: 2)
        XCTAssertTrue(plainPixel == nil || plainPixel!.alpha < 0.05, "plain text must not paint a bar")
    }

    @MainActor
    func testRule_MeasuredWidth_SpansFullProposedWidth() async {
        let node = TextNode(" ", ruleColor: ruleColor)
        let table = flatten(node, itemID: "row")
        let layout = await measureNode(table, nodeIndex: 0, width: 400, textPool: TextMeasurementPool())
        XCTAssertEqual(layout.totalFrame.width, 400, "a rule must span the full proposed width")
    }

    func testRule_Raster_PaintsAcrossFullWidthWithMargin() throws {
        let rule = descriptor(" ", ruleColor: ruleColor)
        let measured = TextMeasurementContext().measure(rule, width: 400)
        let image = try XCTUnwrap(rasterizeText(
            rule, layoutWidth: 400, outputSize: CGSize(width: 400, height: measured.height), scale: 1
        ))
        XCTAssertEqual(image.width, 400)
        let row = try XCTUnwrap((0..<image.height).first { (pixelColor(in: image, x: 2, y: $0)?.alpha ?? 0) > 0.5 },
                                "the rule was never painted")
        XCTAssertGreaterThan(row, 2, "the rule must not sit flush against the top edge")
        XCTAssertGreaterThan(image.height - 1 - row, 2, "the rule must not sit flush against the bottom edge")
        for x in [2, image.width - 3] {
            let pixel = try XCTUnwrap(pixelColor(in: image, x: x, y: row))
            XCTAssertEqual(pixel.alpha, 1, accuracy: 0.05)
            XCTAssertEqual(pixel.red, ruleColor.red, accuracy: 0.05)
        }
    }

    // MARK: - Helpers

    private struct RGBA { let red: CGFloat; let green: CGFloat; let blue: CGFloat; let alpha: CGFloat }

    /// Reads back one pixel, un-premultiplied. `nil` outside the image.
    private func pixelColor(in image: CGImage, x: Int, y: Int) -> RGBA? {
        guard x >= 0, y >= 0, x < image.width, y < image.height else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(image, in: CGRect(x: -CGFloat(x), y: -CGFloat(image.height - 1 - y), width: CGFloat(image.width), height: CGFloat(image.height)))
        let alpha = CGFloat(pixel[3]) / 255
        guard alpha > 0 else { return RGBA(red: 0, green: 0, blue: 0, alpha: 0) }
        return RGBA(red: CGFloat(pixel[0]) / 255 / alpha, green: CGFloat(pixel[1]) / 255 / alpha,
                    blue: CGFloat(pixel[2]) / 255 / alpha, alpha: alpha)
    }
}
#endif
