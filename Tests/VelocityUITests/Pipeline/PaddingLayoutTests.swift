// PaddingLayoutTests.swift

#if canImport(UIKit)
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class PaddingLayoutTests: XCTestCase {

    private let pool = TextMeasurementPool(capacity: 1)
    private let url = URL(string: "https://example.com/a.jpg")!

    private func measure(_ node: any RenderNode, width: CGFloat = 300) async -> (NodeTable, ResolvedLayout) {
        let table = flatten(node, itemID: "padding")
        let layout = await measureNode(table, nodeIndex: 0, width: width, textPool: pool)
        return (table, layout)
    }

    func testUnpaddedTableHasNoPaddings() {
        let table = flatten(VStackNode { AsyncImageNode(url: url, aspectRatio: 1) }, itemID: "plain")
        XCTAssertNil(table.paddings)
        XCTAssertEqual(table.padding(at: 0), .zero)
    }

    func testPaddedImageDrawsInsideItsPadding() async {
        let (_, layout) = await measure(AsyncImageNode(url: url, aspectRatio: 1).padding(10))
        XCTAssertEqual(layout.totalFrame, CGRect(x: 0, y: 0, width: 300, height: 300))
        XCTAssertEqual(layout.contentFrame, CGRect(x: 10, y: 10, width: 280, height: 280))
    }

    func testPaddedContainerShiftsChildren() async throws {
        let node = VStackNode(spacing: 0) {
            AsyncImageNode(url: url, aspectRatio: 2)
        }.padding(VEdgeInsets(top: 4, leading: 6, bottom: 8, trailing: 10))
        let (_, layout) = await measure(node)
        XCTAssertEqual(layout.totalFrame, CGRect(x: 0, y: 0, width: 300, height: 142 + 12))
        let child = try XCTUnwrap(layout.children.first)
        XCTAssertEqual(child.totalFrame, CGRect(x: 6, y: 4, width: 284, height: 142))
    }

    func testPaddingInsideFrameShrinksTheContent() async {
        // .padding(8).frame(height: 100): the 100pt slot holds the padding.
        let node = AsyncImageNode(url: url, aspectRatio: 1, contentMode: .fill).padding(8).frame(height: 100)
        let (table, layout) = await measure(node)
        XCTAssertEqual(table.padding(at: 0), PaddingSpec(inner: VEdgeInsets(all: 8)))
        XCTAssertEqual(layout.totalFrame, CGRect(x: 0, y: 0, width: 300, height: 100))
        XCTAssertEqual(layout.contentFrame, CGRect(x: 8, y: 8, width: 284, height: 84))
    }

    func testPaddingOutsideFrameWrapsTheSlot() async {
        // .frame(height: 100).padding(8): the padding goes around the 100pt slot.
        let node = AsyncImageNode(url: url, aspectRatio: 1, contentMode: .fill).frame(height: 100).padding(8)
        let (table, layout) = await measure(node)
        XCTAssertEqual(table.padding(at: 0), PaddingSpec(outer: VEdgeInsets(all: 8)))
        XCTAssertEqual(layout.totalFrame, CGRect(x: 0, y: 0, width: 300, height: 116))
        XCTAssertEqual(layout.contentFrame, CGRect(x: 8, y: 8, width: 284, height: 100))
    }

    func testNestedPaddingsAddUp() async {
        let node = AsyncImageNode(url: url, aspectRatio: 1).padding(4).padding(VEdgeInsets(horizontal: 6, vertical: 0))
        let (table, layout) = await measure(node)
        XCTAssertEqual(table.padding(at: 0).outer, VEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10))
        XCTAssertEqual(layout.contentFrame, CGRect(x: 10, y: 4, width: 280, height: 280))
    }

    func testPaddingChangesLayoutHashButNotAppearanceHash() {
        let plain = AsyncImageNode(url: url, aspectRatio: 1)
        let a = plain.padding(4), b = plain.padding(5)
        XCTAssertNotEqual(a.layoutHash, b.layoutHash)
        XCTAssertNotEqual(a.layoutHash, plain.layoutHash)
        XCTAssertEqual(a.appearanceHash, plain.appearanceHash)
    }

    func testIntrinsicHeightMatchesMeasureForPaddedImage() async throws {
        for node in [
            AsyncImageNode(url: url, aspectRatio: 1.5).padding(7) as any RenderNode,
            AsyncImageNode(url: url, aspectRatio: 1.5).padding(7).frame(height: 90),
            AsyncImageNode(url: url, aspectRatio: 1.5).frame(width: 200).padding(VEdgeInsets(top: 3, leading: 1, bottom: 5, trailing: 2)),
        ] {
            let (table, layout) = await measure(node)
            let estimate = try XCTUnwrap(intrinsicHeight(for: table, width: 300))
            XCTAssertEqual(estimate, layout.totalFrame.height, accuracy: 0.001)
        }
    }

    func testPaddedFlexibleTextInHStackWrapsInsideItsPadding() async throws {
        let text = TextNode("tag tag tag tag tag tag tag tag tag tag", font: VFontDescriptor(size: 14, weight: VFontDescriptor.regularWeight))
        let node = HStackNode(spacing: 0) { text.padding(20) }
        let (_, layout) = await measure(node, width: 120)
        let child = try XCTUnwrap(layout.children.first)
        let content = try XCTUnwrap(child.contentFrame)
        XCTAssertLessThanOrEqual(content.width, 80, "text measured at the width left after padding")
        XCTAssertEqual(content.minX, 20)
        XCTAssertEqual(child.totalFrame.height, content.height + 40, accuracy: 0.001)
    }

    func testPaddedChatBubbleKeepsBubbleAroundTheText() async throws {
        let chrome = VEdgeInsets(all: 6)
        let text = TextNode("hello", font: VFontDescriptor(size: 14, weight: VFontDescriptor.regularWeight))
            .roundedBackground(cornerRadius: 8, color: VColorDescriptor(red: 0, green: 0, blue: 1, alpha: 1), padding: chrome)
        let (table, layout) = await measure(text.padding(10))
        let fragments = extractFragments(table: table, layout: layout)
        let bubble = try XCTUnwrap(fragments.first { if case .roundedBackground = $0.content { return true }; return false })
        let label = try XCTUnwrap(fragments.first { if case .text = $0.content { return true }; return false })
        XCTAssertEqual(bubble.frame.minX, 10)
        XCTAssertEqual(bubble.frame.minY, 10)
        XCTAssertEqual(label.frame.minX, bubble.frame.minX + 6)
        XCTAssertEqual(label.frame.maxY, bubble.frame.maxY - 6, accuracy: 0.001)
        XCTAssertEqual(layout.totalFrame.height, bubble.frame.height + 20, accuracy: 0.001)
    }
}
#endif
