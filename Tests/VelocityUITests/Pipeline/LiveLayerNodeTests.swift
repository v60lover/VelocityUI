// LiveLayerNodeTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

private struct Pulse: LiveLayerContent {
    var color: Int
    var duration: TimeInterval { 0.3 }
    @MainActor func makeLayer(size: CGSize) -> CALayer { CALayer() }
    func poster(progress: Double, size: CGSize, scale: CGFloat) -> CGImage? { nil }
}

@MainActor
final class LiveLayerNodeTests: XCTestCase {

    private let pool = TextMeasurementPool(capacity: 1)

    private func live(color: Int = 0, playback: LivePlayback = .once, trigger: Int = 0) -> LiveLayerNode {
        LiveLayerNode(Pulse(color: color), size: CGSize(width: 48, height: 40), playback: playback, trigger: trigger)
    }

    private func card(_ node: any RenderNode) -> any RenderNode {
        VStackNode(alignment: .leading, spacing: 8) { TextNode("title"); node }
    }

    func testFlattenCarriesTheDescriptor() throws {
        let table = flatten(live(color: 3, playback: .loop, trigger: 7), itemID: "a")
        guard case .live(let d) = table.nodes[0] else { return XCTFail("expected .live, got \(table.nodes[0])") }
        XCTAssertEqual(d.size, CGSize(width: 48, height: 40))
        XCTAssertEqual(d.playback, .loop)
        XCTAssertEqual(d.trigger, 7)
        XCTAssertEqual(d.content as? Pulse, Pulse(color: 3))
    }

    func testSlotKeepsItsFixedSizeWhateverTheProposedWidth() async {
        for width in [CGFloat(100), 300, 1000] {
            let table = flatten(live(), itemID: "a")
            let layout = await measureNode(table, nodeIndex: 0, width: width, textPool: pool)
            XCTAssertEqual(layout.totalFrame.size, CGSize(width: 48, height: 40), "width \(width)")
        }
    }

    func testFragmentIsALiveLeafAtItsAbsolutePosition() async throws {
        let table = flatten(card(live()), itemID: "a")
        let layout = await measureNode(table, nodeIndex: 0, width: 300, textPool: pool)
        let fragments = extractFragments(table: table, layout: layout)
        let liveFragment = try XCTUnwrap(fragments.first { if case .live = $0.content { true } else { false } })
        let text = try XCTUnwrap(fragments.first { if case .text = $0.content { true } else { false } })
        XCTAssertEqual(liveFragment.frame.size, CGSize(width: 48, height: 40))
        XCTAssertEqual(liveFragment.frame.minX, 0)
        XCTAssertEqual(liveFragment.frame.minY, text.frame.maxY + 8, accuracy: 0.5)
    }

    func testTriggerContentAndPlaybackAreAppearanceOnly() {
        let base = live()
        for changed in [live(trigger: 1), live(color: 1), live(playback: .loop)] {
            XCTAssertEqual(changed.layoutHash, base.layoutHash)
            XCTAssertNotEqual(changed.appearanceHash, base.appearanceHash)
        }
        let resized = LiveLayerNode(Pulse(color: 0), size: CGSize(width: 48, height: 41))
        XCTAssertNotEqual(resized.layoutHash, base.layoutHash)
    }

    func testTriggerChangeClassifiesAsAppearanceNotLayout() {
        let before = flatten(card(live(trigger: 1)), itemID: "a")
        let after = flatten(card(live(trigger: 2)), itemID: "a")
        XCTAssertEqual(classify(before, after, dimensionCache: nil), .appearance)
    }

    func testLiveIsAFixedSizeBlockLeaf() throws {
        let table = flatten(card(live()), itemID: "a")
        XCTAssertTrue(table.isBlockLeaf(at: 2))
        let contract = try XCTUnwrap(table.blockRenderContract(at: 2, itemID: "a"))
        guard case .fixed(let size) = contract.geometry else { return XCTFail("expected .fixed geometry") }
        XCTAssertEqual(size, CGSize(width: 48, height: 40))
    }

    func testVisibilityTrackerReportsLiveUnderTheRenderIDKey() throws {
        let table = flatten(card(live().renderID("burst")), itemID: "a")
        let refs = MediaFragmentRef.refs(in: table, itemIndex: 4)
        XCTAssertEqual(refs.count, 1)
        let ref = try XCTUnwrap(refs.first)
        XCTAssertEqual(ref.kind, .live)
        XCTAssertEqual(ref.nodeIndex, 2)
        XCTAssertEqual(ref.itemIndex, 4)
        XCTAssertEqual(ref.key.blockID, BlockID("burst"))
    }
}
#endif
