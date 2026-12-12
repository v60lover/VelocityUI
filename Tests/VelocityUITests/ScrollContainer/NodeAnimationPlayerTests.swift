// NodeAnimationPlayerTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class NodeAnimationPlayerTests: XCTestCase {
    private let pool = TextMeasurementPool(capacity: 1)
    private let heartIndex = 2

    private func table(trigger: Int?, itemID: String = "post", scale: Double = 1.3) -> NodeTable {
        var heart: any RenderNode = AsyncImageNode(url: URL(string: "https://example.com/heart.png"), aspectRatio: 1)
            .frame(width: 24, height: 24)
        if let trigger { heart = heart.animation(.pulse(scale: scale), trigger: trigger) }
        return flatten(VStackNode(alignment: .leading, spacing: 8) { TextNode("title"); heart }, itemID: itemID)
    }

    private func laidOutCell(_ table: NodeTable) async -> RenderCell {
        let layout = await measureNode(table, nodeIndex: 0, width: 300, textPool: pool)
        let cell = RenderCell()
        cell.layer.frame = CGRect(x: 0, y: 0, width: 300, height: 100)
        cell.applyLayout(extractFragments(table: table, layout: layout))
        return cell
    }

    private func heartLayer(_ cell: RenderCell) throws -> CALayer {
        let identity = try XCTUnwrap(cell.layerIdentityByFragmentID[heartIndex])
        return try XCTUnwrap(cell.sublayers[identity])
    }

    private func pulse(on cell: RenderCell) throws -> CAKeyframeAnimation? {
        try heartLayer(cell).animation(forKey: RenderCell.nodeAnimationKey) as? CAKeyframeAnimation
    }

    func testFirstSightRecordsTheTriggerWithoutPlaying() async throws {
        let player = NodeAnimationPlayer()
        let first = table(trigger: 4)
        let cell = await laidOutCell(first)
        guard case .image = first.nodes[heartIndex] else { return XCTFail("heart is not node \(heartIndex)") }
        player.sync(cell: cell, table: first)
        XCTAssertNil(try pulse(on: cell))
    }

    func testChangedTriggerPlaysOnTheNodesOwnLayer() async throws {
        let player = NodeAnimationPlayer()
        let cell = await laidOutCell(table(trigger: 0))
        player.sync(cell: cell, table: table(trigger: 0))
        player.sync(cell: cell, table: table(trigger: 1))
        let animation = try XCTUnwrap(try pulse(on: cell))
        XCTAssertEqual(animation.keyPath, "transform.scale")
        XCTAssertEqual(animation.values as? [Double], [1, 1.3, 1])
        XCTAssertEqual(animation.duration, 0.3)
        XCTAssertTrue(animation.isRemovedOnCompletion)
    }

    func testSameTriggerAgainDoesNotReplay() async throws {
        let player = NodeAnimationPlayer()
        let cell = await laidOutCell(table(trigger: 0))
        player.sync(cell: cell, table: table(trigger: 0))
        player.sync(cell: cell, table: table(trigger: 1))
        try heartLayer(cell).removeAllAnimations()
        player.sync(cell: cell, table: table(trigger: 1))
        XCTAssertNil(try pulse(on: cell))
    }

    /// Scroll-back: the item comes back in a fresh cell with the trigger it already played.
    func testScrollBackInAnotherCellDoesNotReplay() async throws {
        let player = NodeAnimationPlayer()
        let first = await laidOutCell(table(trigger: 0))
        player.sync(cell: first, table: table(trigger: 0))
        player.sync(cell: first, table: table(trigger: 1))
        let second = await laidOutCell(table(trigger: 1))
        player.sync(cell: second, table: table(trigger: 1))
        XCTAssertNil(try pulse(on: second))
    }

    func testItemsAreRememberedSeparately() async throws {
        let player = NodeAnimationPlayer()
        let cell = await laidOutCell(table(trigger: 0, itemID: "a"))
        player.sync(cell: cell, table: table(trigger: 0, itemID: "a"))
        player.sync(cell: cell, table: table(trigger: 5, itemID: "b"))
        XCTAssertNil(try pulse(on: cell), "first sight of item b only records its trigger")
    }

    /// A trigger that changes while the node has no layer is consumed, so it cannot play later.
    func testTriggerChangeWithoutALayerIsNotPlayedLate() async throws {
        let player = NodeAnimationPlayer()
        player.sync(cell: RenderCell(), table: table(trigger: 0))
        player.sync(cell: RenderCell(), table: table(trigger: 1))
        let cell = await laidOutCell(table(trigger: 1))
        player.sync(cell: cell, table: table(trigger: 1))
        XCTAssertNil(try pulse(on: cell))
    }

    func testCancelRemovesAnAnimationInFlight() async throws {
        let player = NodeAnimationPlayer()
        let cell = await laidOutCell(table(trigger: 0))
        player.sync(cell: cell, table: table(trigger: 0))
        player.sync(cell: cell, table: table(trigger: 1))
        XCTAssertNotNil(try pulse(on: cell))
        cell.cancelNodeAnimations()
        XCTAssertNil(try pulse(on: cell))
    }

    func testUnanimatedTableTouchesNothing() async throws {
        let player = NodeAnimationPlayer()
        let cell = await laidOutCell(table(trigger: nil))
        player.sync(cell: cell, table: table(trigger: nil))
        XCTAssertEqual(player.store.count, 0)
        XCTAssertNil(try pulse(on: cell))
    }

    func testKeyframeAnimationSpacesEasingPerSegment() {
        let spec = NodeAnimation.keyframes(.opacity, values: [1, 0.2, 1, 0.5], keyTimes: [0, 0.2, 0.6, 1], duration: 1)
        let animation = RenderCell.makeKeyframeAnimation(spec)
        XCTAssertEqual(animation.keyPath, "opacity")
        XCTAssertEqual(animation.keyTimes, [0, 0.2, 0.6, 1])
        XCTAssertEqual(animation.timingFunctions?.count, 3)
    }
}
#endif
