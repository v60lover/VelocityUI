// RenderCellZOrderTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class RenderCellZOrderTests: XCTestCase {

    private let frame = CGRect(x: 0, y: 0, width: 80, height: 24)
    private let fill = RoundedBackgroundDescriptor(cornerRadius: 12, color: VColorDescriptor(red: 0, green: 0, blue: 1, alpha: 1))

    private func text(_ id: Int) -> Fragment {
        Fragment(id: id, content: .text(TextDescriptor(
            content: "#tag", font: VFontDescriptor(size: 14, weight: 0),
            color: VColorDescriptor(red: 0, green: 0, blue: 0, alpha: 1),
            lineLimit: nil, lineBreakMode: 0, layoutHash: id, appearanceHash: id)), frame: frame)
    }

    private func background(_ id: Int) -> Fragment {
        Fragment(id: id, content: .roundedBackground(fill), frame: frame)
    }

    private func stackIndex(_ cell: RenderCell, _ fragment: Fragment) throws -> Int {
        let identity = try XCTUnwrap(cell.layerIdentityByFragmentID[fragment.id])
        let layer = try XCTUnwrap(cell.sublayers[identity])
        return try XCTUnwrap(cell.contentLayer.sublayers?.firstIndex { $0 === layer })
    }

    private func makeCell() -> RenderCell {
        let cell = RenderCell()
        cell.layer.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        return cell
    }

    /// Recycle case from the device: id 5 was text in the old item and keeps its old layer; the
    /// new item's background (id 4) gets a fresh layer, which used to be appended on top.
    func testFreshBackgroundGoesBelowReusedTextOnRecycle() throws {
        let cell = makeCell()
        cell.applyLayout([text(5)])
        let recycled = [background(4), text(5)]
        cell.applyLayout(recycled)
        XCTAssertLessThan(try stackIndex(cell, recycled[0]), try stackIndex(cell, recycled[1]),
                          "background must sit below its text")
    }

    func testOrderFollowsFragmentsAfterKindsSwapAcrossRecycles() throws {
        let cell = makeCell()
        cell.applyLayout([background(1), text(2), background(3), text(4)])
        let swapped = [background(2), text(1), background(4), text(3)]
        cell.applyLayout(swapped)
        let order = try swapped.map { try stackIndex(cell, $0) }
        XCTAssertEqual(order, order.sorted(), "layers stack in fragment order")
    }

    func testSteadyStateKeepsTheSameLayersInPlace() throws {
        let cell = makeCell()
        let fragments = [background(1), text(2)]
        cell.applyLayout(fragments)
        let before = cell.contentLayer.sublayers ?? []
        cell.applyLayout(fragments)
        let after = cell.contentLayer.sublayers ?? []
        XCTAssertEqual(before.count, after.count)
        XCTAssertTrue(zip(before, after).allSatisfy { $0 === $1 })
    }
}
#endif
