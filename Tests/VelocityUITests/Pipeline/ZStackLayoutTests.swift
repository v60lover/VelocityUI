// ZStackLayoutTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

/// A ZStack places each child inside its box (the largest child) by its alignment, like SwiftUI.
@MainActor
final class ZStackLayoutTests: XCTestCase {
    private let pool = TextMeasurementPool(capacity: 1)
    private let url = URL(string: "https://example.com/i.jpg")!

    private func box(_ w: CGFloat, _ h: CGFloat) -> any RenderNode {
        AsyncImageNode(url: url, aspectRatio: 1).frame(width: w, height: h)
    }

    /// A 300x200 photo with a 40x20 badge on top.
    private func badgeFrame(_ alignment: VAlignment?) async -> (layout: CGRect, drawn: CGRect) {
        let stack = alignment.map { a in ZStackNode(alignment: a) { box(300, 200); box(40, 20) } }
            ?? ZStackNode { box(300, 200); box(40, 20) }
        let table = flatten(stack, itemID: "z")
        let layout = await measureNode(table, nodeIndex: 0, width: 300, textPool: pool)
        let fragments = extractFragments(table: table, layout: layout)
        let drawn = fragments.first { $0.frame.size == CGSize(width: 40, height: 20) }?.frame ?? .null
        return (layout.children[1].totalFrame, drawn)
    }

    func testEachAlignmentPlacesTheBadgeInsideThePhoto() async {
        let cases: [(VAlignment, CGPoint)] = [
            (.topLeading, CGPoint(x: 0, y: 0)), (.top, CGPoint(x: 130, y: 0)), (.topTrailing, CGPoint(x: 260, y: 0)),
            (.leading, CGPoint(x: 0, y: 90)), (.center, CGPoint(x: 130, y: 90)), (.trailing, CGPoint(x: 260, y: 90)),
            (.bottomLeading, CGPoint(x: 0, y: 180)), (.bottom, CGPoint(x: 130, y: 180)),
            (.bottomTrailing, CGPoint(x: 260, y: 180)),
        ]
        for (alignment, origin) in cases {
            let frames = await badgeFrame(alignment)
            XCTAssertEqual(frames.layout.origin, origin, "\(alignment) in layout")
            XCTAssertEqual(frames.drawn.origin, origin, "\(alignment) where the badge is drawn")
        }
    }

    func testTheDefaultIsCenterLikeSwiftUI() async {
        let frames = await badgeFrame(nil)
        XCTAssertEqual(frames.layout.origin, CGPoint(x: 130, y: 90))
    }

    func testTheLargestChildFillsTheBoxAndSetsItsSize() async {
        let table = flatten(ZStackNode(alignment: .bottomTrailing) { box(300, 200); box(40, 20) }, itemID: "z")
        let layout = await measureNode(table, nodeIndex: 0, width: 300, textPool: pool)
        XCTAssertEqual(layout.totalFrame.size, CGSize(width: 300, height: 200))
        XCTAssertEqual(layout.children[0].totalFrame, CGRect(x: 0, y: 0, width: 300, height: 200))
    }
}
#endif
