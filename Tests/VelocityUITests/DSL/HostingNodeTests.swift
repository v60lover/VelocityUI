// HostingNodeTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

private struct MapStub: HostedViewContent {
    let city: String
    @MainActor func makeView() -> UIView {
        let v = UIView()
        v.accessibilityIdentifier = city
        return v
    }
    @MainActor func update(_ view: UIView) -> Bool {
        view.accessibilityIdentifier = city
        return true
    }
}

private struct NoUpdateStub: HostedViewContent {
    @MainActor func makeView() -> UIView { UIView() }
}

final class HostingNodeTests: XCTestCase {

    @MainActor func testFlattenEmitsHostingWithContentAndSize() throws {
        let table = flatten(VStackNode(spacing: 0) {
            TextNode("above")
            HostingNode(MapStub(city: "Paris"), size: CGSize(width: 120, height: 80))
            TextNode("below")
        }, itemID: "i")
        guard case .hosting(let d) = table.nodes[2] else { return XCTFail("expected .hosting at 2") }
        XCTAssertEqual(d.hostedSize, .fixed(CGSize(width: 120, height: 80)))
        XCTAssertEqual(d.content?.hashable, AnyHashable(MapStub(city: "Paris")))
        let view = try XCTUnwrap(d.content?.makeView())
        XCTAssertEqual(view.accessibilityIdentifier, "Paris")
    }

    @MainActor func testUpdateAppliesNewValueAndDefaultAsksForRebuild() throws {
        let paris = HostingNode(MapStub(city: "Paris"), height: 200).descriptor
        let tokyo = HostingNode(MapStub(city: "Tokyo"), height: 200).descriptor
        let view = try XCTUnwrap(paris.content?.makeView())
        XCTAssertEqual(tokyo.content?.update(view), true)
        XCTAssertEqual(view.accessibilityIdentifier, "Tokyo")
        XCTAssertEqual(HostingNode(NoUpdateStub(), height: 10).descriptor.content?.update(view), false)
    }

    func testLayoutHashFollowsSizeOnlyAndAppearanceFollowsContentOnly() {
        let a = HostingNode(MapStub(city: "Paris"), height: 200)
        let b = HostingNode(MapStub(city: "Tokyo"), height: 200)
        let c = HostingNode(MapStub(city: "Paris"), height: 240)
        XCTAssertEqual(a.layoutHash, b.layoutHash)
        XCTAssertNotEqual(a.appearanceHash, b.appearanceHash)
        XCTAssertNotEqual(a.layoutHash, c.layoutHash)
        XCTAssertEqual(a.appearanceHash, c.appearanceHash)
        XCTAssertNotEqual(a.layoutHash, HostingNode(MapStub(city: "Paris"), size: CGSize(width: 0, height: 200)).layoutHash)
    }

    @MainActor func testFillWidthTakesProposedWidthAndFixedKeepsItsSize() async {
        let pool = TextMeasurementPool()
        let fill = flatten(HostingNode(MapStub(city: "P"), height: 200), itemID: "a")
        let fillLayout = await measureNode(fill, nodeIndex: 0, width: 343, textPool: pool)
        XCTAssertEqual(fillLayout.totalFrame.size, CGSize(width: 343, height: 200))
        let fixed = flatten(HostingNode(MapStub(city: "P"), size: CGSize(width: 90, height: 60)), itemID: "b")
        let fixedLayout = await measureNode(fixed, nodeIndex: 0, width: 343, textPool: pool)
        XCTAssertEqual(fixedLayout.totalFrame.size, CGSize(width: 90, height: 60))
    }

    @MainActor func testContentChangeIsAppearanceOnly() {
        let old = flatten(HostingNode(MapStub(city: "Paris"), height: 200), itemID: "i")
        let new = flatten(HostingNode(MapStub(city: "Tokyo"), height: 200), itemID: "i")
        guard case .appearance = classify(old, new, dimensionCache: nil) else {
            return XCTFail("a content-only change must not re-measure")
        }
        let taller = flatten(HostingNode(MapStub(city: "Paris"), height: 240), itemID: "i")
        guard case .layout = classify(old, taller, dimensionCache: nil) else {
            return XCTFail("a size change must re-measure")
        }
    }

    @MainActor func testHostingIsABlockLeafSoTrailingTextKeepsAStableKey() async {
        let table = flatten(VStackNode(spacing: 0) {
            TextNode("above")
            HostingNode(MapStub(city: "Paris"), height: 50)
            TextNode("below")
        }, itemID: "i")
        let ordinals = table.leafOrdinals()
        XCTAssertEqual(ordinals[1], 0)
        XCTAssertEqual(ordinals[2], 1)
        XCTAssertEqual(ordinals[3], 2)
        let layout = await measureNode(table, nodeIndex: 0, width: 300, textPool: TextMeasurementPool())
        let fragments = extractFragments(table: table, layout: layout)
        let below = fragments.first { $0.id == 3 }
        XCTAssertNotNil(below)
        if let below {
            XCTAssertEqual(
                canonicalBlockKey(boxedItemID: table.itemID, fragment: below, logicalOrdinal: ordinals[below.id] ?? -1),
                canonicalBlockKey(itemID: "i", blockID: nil, logicalOrdinal: 2))
        }
        XCTAssertTrue(fragments.contains { $0.id == 2 && $0.frame.size == CGSize(width: 300, height: 50) })
    }
}
#endif
