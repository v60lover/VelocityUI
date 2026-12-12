// HStackLayoutTests.swift

#if canImport(UIKit)
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

final class HStackLayoutTests: XCTestCase {
    private let pool = TextMeasurementPool(capacity: 1)

    private func box(_ side: CGFloat) -> any RenderNode {
        AsyncImageNode(url: nil, aspectRatio: 1).frame(width: side, height: side)
    }

    private func measure(_ row: HStackNode, width: CGFloat = 300) async -> ResolvedLayout {
        await measureNode(flatten(row, itemID: "row"), nodeIndex: 0, width: width, textPool: pool)
    }

    private func frames(_ layout: ResolvedLayout) -> [CGRect] { layout.children.map(\.totalFrame) }

    /// The live layers demo row: a 36 pt heart, a text and a 24 pt spinner.
    private func mixedRow(_ alignment: VVerticalAlignment) -> HStackNode {
        HStackNode(alignment: alignment, spacing: 8) { box(36); TextNode("111 likes"); box(24) }
    }

    func testCenterAlignsEveryChildOnTheRowsMiddle() async {
        let layout = await measure(mixedRow(.center))
        XCTAssertEqual(layout.totalFrame.height, 36)
        for frame in frames(layout) { XCTAssertEqual(frame.midY, 18, accuracy: 0.5, "\(frame)") }
    }

    func testTopKeepsEveryChildAtTheTop() async {
        let layout = await measure(mixedRow(.top))
        for frame in frames(layout) { XCTAssertEqual(frame.minY, 0, "\(frame)") }
    }

    func testBottomAlignsEveryChildOnTheRowsBottom() async {
        let layout = await measure(mixedRow(.bottom))
        for frame in frames(layout) { XCTAssertEqual(frame.maxY, 36, accuracy: 0.5, "\(frame)") }
    }

    func testSpacerPushesTheNextChildToTheTrailingEdge() async {
        let layout = await measure(HStackNode(spacing: 8) { box(36); SpacerNode(); box(24) })
        XCTAssertEqual(layout.totalFrame.width, 300)
        XCTAssertEqual(frames(layout)[2].maxX, 300)
        XCTAssertEqual(frames(layout)[1].width, 300 - 36 - 24 - 16)
    }

    func testTextKeepsItsNaturalWidthBeforeASpacer() async {
        let layout = await measure(HStackNode(spacing: 8) { TextNode("111 likes"); SpacerNode(); TextNode("Share") })
        let texts = [frames(layout)[0], frames(layout)[2]]
        XCTAssertLessThan(texts[0].width, 100)
        XCTAssertEqual(texts[1].maxX, 300, accuracy: 0.5)
    }

    func testTwoSpacersSplitTheLeftoverEvenly() async {
        let layout = await measure(HStackNode(spacing: 0) { box(20); SpacerNode(); box(20); SpacerNode(); box(20) })
        XCTAssertEqual(frames(layout)[1].width, 120)
        XCTAssertEqual(frames(layout)[3].width, 120)
        XCTAssertEqual(frames(layout)[2].minX, 140)
    }

    func testSpacerNeverShrinksBelowItsMinLength() async {
        let layout = await measure(HStackNode(spacing: 0) { box(200); SpacerNode(minLength: 50); box(200) })
        XCTAssertEqual(frames(layout)[1].width, 50)
        XCTAssertEqual(frames(layout)[2].minX, 250)
    }

    func testFramedSpacerKeepsItsWidth() async {
        let layout = await measure(HStackNode(spacing: 0) { box(20); SpacerNode().frame(width: 10); box(20) })
        XCTAssertEqual(frames(layout)[1].width, 10)
        XCTAssertEqual(layout.totalFrame.width, 50)
    }

    func testRowWithoutSpacerStillHugsItsChildren() async {
        let layout = await measure(HStackNode(spacing: 8) { box(36); box(24) })
        XCTAssertEqual(layout.totalFrame.width, 68)
        XCTAssertEqual(frames(layout)[1].minX, 44)
    }
}
#endif
