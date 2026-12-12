// NestedTextRasterWidthTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

/// Text in a narrower column must be drawn with the line breaks it was measured with.
@MainActor
final class NestedTextRasterWidthTests: XCTestCase {
    private let pool = TextMeasurementPool(capacity: 1)
    private let cellWidth: CGFloat = 393
    private let body = String(repeating: "Threads-style post body that wraps over several lines. ", count: 6)

    private func post() -> any RenderNode {
        HStackNode(alignment: .top, spacing: 10) {
            AsyncImageNode(url: URL(string: "https://example.com/a.jpg")!, aspectRatio: 1).frame(width: 36, height: 36)
            VStackNode(alignment: .leading, spacing: 4) { TextNode(body) }
        }.padding(16)
    }

    private func textFragment() async -> (NodeTable, [Fragment], Fragment) {
        let table = flatten(post(), itemID: "p")
        let layout = await measureNode(table, nodeIndex: 0, width: cellWidth, textPool: pool)
        let fragments = extractFragments(table: table, layout: layout)
        let text = fragments.first { if case .text = $0.content { return true }; return false }!
        return (table, fragments, text)
    }

    func testTextRemembersTheColumnItWasMeasuredIn() async {
        let (_, _, text) = await textFragment()
        let column = cellWidth - 32 - 36 - 10
        XCTAssertEqual(text.textColumnWidth ?? 0, column, accuracy: 0.5)
        XCTAssertLessThanOrEqual(text.frame.width, column + 0.5)
    }

    func testRasterWrapsAtTheColumnNotTheCellWidth() async throws {
        let (table, fragments, text) = await textFragment()
        guard case .text(let d) = text.content else { return XCTFail("text fragment") }
        let artifacts = rasterizeTextArtifacts(table: table, fragments: fragments, layoutWidth: cellWidth, scale: 2, reusableFrom: nil)
        let drawn = try XCTUnwrap(artifacts.first { $0.fragmentID == text.id }?.image)
        let expected = try XCTUnwrap(rasterizeText(
            d, layoutWidth: textWrapWidth(d, columnWidth: text.textColumnWidth ?? 0),
            outputSize: text.frame.size, scale: 2))
        let wide = try XCTUnwrap(rasterizeText(
            d, layoutWidth: textWrapWidth(d, columnWidth: cellWidth), outputSize: text.frame.size, scale: 2))
        XCTAssertNotEqual(bytes(wide), bytes(expected), "the cell width would break lines differently")
        XCTAssertEqual(bytes(drawn), bytes(expected), "raster uses the measured column")
    }

    private func bytes(_ image: CGImage) -> Data? {
        image.dataProvider?.data as Data?
    }
}
#endif
