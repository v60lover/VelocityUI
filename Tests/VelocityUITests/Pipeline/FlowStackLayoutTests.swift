// FlowStackLayoutTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class FlowStackLayoutTests: XCTestCase {

    private let pool = TextMeasurementPool(capacity: 1)
    private let url = URL(string: "https://example.com/i.jpg")!

    private func layout(_ node: any RenderNode, width: CGFloat = 300) async -> (ResolvedLayout, [Fragment]) {
        let table = flatten(node, itemID: "flow")
        let layout = await measureNode(table, nodeIndex: 0, width: width, textPool: pool)
        return (layout, extractFragments(table: table, layout: layout))
    }

    private func tag(_ w: CGFloat, _ h: CGFloat = 20) -> any RenderNode {
        AsyncImageNode(url: url, aspectRatio: 1).frame(width: w, height: h)
    }

    private func frames(_ layout: ResolvedLayout) -> [CGRect] { layout.children.map(\.totalFrame) }

    func testChildThatFitsExactlyStaysOnTheLine() async {
        let node = FlowStackNode(spacing: 10, lineSpacing: 4) { tag(100); tag(100); tag(80); tag(20) }
        let (layout, _) = await layout(node)
        XCTAssertEqual(frames(layout), [
            CGRect(x: 0, y: 0, width: 100, height: 20),
            CGRect(x: 110, y: 0, width: 100, height: 20),
            CGRect(x: 220, y: 0, width: 80, height: 20),
            CGRect(x: 0, y: 24, width: 20, height: 20),
        ])
        XCTAssertEqual(layout.totalFrame, CGRect(x: 0, y: 0, width: 300, height: 44))
    }

    func testNoSpacingAtLineStartOrEnd() async {
        // 150 + 10 + 150 = 310 > 300: the second tag wraps and starts flush at x = 0.
        let node = FlowStackNode(spacing: 10, lineSpacing: 0) { tag(150); tag(150) }
        let (layout, _) = await layout(node)
        XCTAssertEqual(frames(layout).map(\.origin), [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 20)])
    }

    func testChildWiderThanTheContainerGetsItsOwnLine() async {
        let node = FlowStackNode(spacing: 8, lineSpacing: 0) { tag(50); tag(400); tag(50) }
        let (layout, _) = await layout(node)
        XCTAssertEqual(frames(layout).map(\.origin), [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 20), CGPoint(x: 0, y: 40)])
    }

    func testLongTextIsProposedTheContainerWidthAndWraps() async {
        let long = String(repeating: "ab ", count: 80)
        let node = FlowStackNode(spacing: 8, lineSpacing: 0) { tag(50); TextNode(long) }
        let (layout, _) = await layout(node, width: 200)
        let text = frames(layout)[1]
        XCTAssertEqual(text.origin, CGPoint(x: 0, y: 20))
        XCTAssertLessThanOrEqual(text.width, 200)
        XCTAssertGreaterThan(text.height, 40, "the text wrapped onto several lines")
    }

    func testEmptyFlowTakesTheWidthAndNoHeight() async {
        let (layout, _) = await layout(FlowStackNode { })
        XCTAssertEqual(layout.totalFrame, CGRect(x: 0, y: 0, width: 300, height: 0))
        XCTAssertTrue(layout.children.isEmpty)
    }

    func testLineHeightIsTheTallestChildAndChildrenAreTopAligned() async {
        let node = FlowStackNode(spacing: 0, lineSpacing: 5) { tag(100, 10); tag(100, 30); tag(200, 10) }
        let (layout, _) = await layout(node)
        XCTAssertEqual(frames(layout).map(\.origin), [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 0, y: 35)])
        XCTAssertEqual(layout.totalFrame.height, 45)
    }

    func testAlignmentIsAppliedPerLine() async {
        // Line 1: 100 + 10 + 100 = 210 (slack 90). Line 2: 120 (slack 180).
        let content: () -> [any RenderNode] = { [self.tag(100), self.tag(100), self.tag(120)] }
        let (center, _) = await layout(FlowStackNode(alignment: .center, spacing: 10, lineSpacing: 0, content))
        XCTAssertEqual(frames(center).map(\.minX), [45, 155, 90])
        let (trailing, _) = await layout(FlowStackNode(alignment: .trailing, spacing: 10, lineSpacing: 0, content))
        XCTAssertEqual(frames(trailing).map(\.minX), [90, 200, 180])
    }

    func testCentredTextChildIsPlacedByTheFlowNotByItsOwnAlignment() async {
        let node = FlowStackNode(spacing: 8) { TextNode("tag", alignment: .center) }
        let (layout, _) = await layout(node)
        XCTAssertEqual(frames(layout).first?.minX, 0)
    }

    func testFragmentsLandAtAbsolutePositionsInsideAStack() async {
        let node = VStackNode(spacing: 0) {
            tag(300, 50)
            FlowStackNode(spacing: 10, lineSpacing: 0) { tag(200); tag(200) }
        }
        let (_, fragments) = await layout(node)
        let images = fragments.filter { if case .image = $0.content { return true }; return false }.map(\.frame)
        XCTAssertEqual(images, [
            CGRect(x: 0, y: 0, width: 300, height: 50),
            CGRect(x: 0, y: 50, width: 200, height: 20),
            CGRect(x: 0, y: 70, width: 200, height: 20),
        ])
    }

    func testLayoutHashCoversSpacingLineSpacingAndAlignment() {
        func flow(_ a: VHorizontalAlignment = .leading, _ s: CGFloat = 8, _ l: CGFloat = 8) -> FlowStackNode {
            FlowStackNode(alignment: a, spacing: s, lineSpacing: l) { tag(10) }
        }
        let base = flow().layoutHash
        XCTAssertEqual(base, flow().layoutHash)
        XCTAssertNotEqual(base, flow(.center).layoutHash)
        XCTAssertNotEqual(base, flow(.leading, 4).layoutHash)
        XCTAssertNotEqual(base, flow(.leading, 8, 4).layoutHash)
        XCTAssertNotEqual(base, HStackNode(spacing: 8) { tag(10) }.layoutHash)
    }

    func testFlowIsAContainerNotABlockLeaf() {
        let table = flatten(FlowStackNode { tag(10) }, itemID: "flow")
        guard case .flow = table.nodes[0] else { return XCTFail("root row is .flow") }
        XCTAssertFalse(table.isBlockLeaf(at: 0))
        XCTAssertTrue(table.isBlockLeaf(at: 1))
    }
}
#endif
