// AnimationModifierTests.swift

#if canImport(UIKit)
import XCTest
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class AnimationModifierTests: XCTestCase {

    private func heart() -> any RenderNode {
        AsyncImageNode(url: URL(string: "https://example.com/heart.png"), aspectRatio: 1)
    }

    private func card(_ node: any RenderNode) -> any RenderNode {
        VStackNode(alignment: .leading, spacing: 8) { TextNode("title"); node }
    }

    func testFlattenRecordsTheBindingAtTheWrappedNode() {
        let table = flatten(card(heart().animation(.pulse(), trigger: 3)), itemID: "a")
        let imageIndex = table.nodes.firstIndex { if case .image = $0 { true } else { false } }
        XCTAssertEqual(imageIndex, 2)
        XCTAssertEqual(table.animation(at: 2), NodeAnimationBinding(animation: .pulse(), trigger: 3))
        XCTAssertNil(table.animation(at: 0))
        XCTAssertNil(table.animation(at: 1))
    }

    func testUnanimatedTreeAllocatesNoColumn() {
        let table = flatten(card(heart()), itemID: "a")
        XCTAssertNil(table.animations)
        XCTAssertNil(table.animation(at: 2))
        XCTAssertNil(table.animation(at: -1))
        XCTAssertNil(table.animation(at: 99))
    }

    func testTriggerAndAnimationStayOutOfBothHashes() {
        let plain = flatten(card(heart()), itemID: "a")
        let first = flatten(card(heart().animation(.pulse(), trigger: 0)), itemID: "a")
        let second = flatten(card(heart().animation(.pulse(scale: 2), trigger: 1)), itemID: "a")
        for table in [first, second] {
            XCTAssertEqual(table.layoutHash, plain.layoutHash)
            XCTAssertEqual(table.appearanceHash, plain.appearanceHash)
        }
    }

    func testModifierComposesWithActionAndRenderID() {
        let node = heart().animation(.pulse(), trigger: 5).action("like").renderID("heart")
        let table = flatten(node, itemID: "a")
        XCTAssertEqual(table.animation(at: 0)?.trigger, 5)
        XCTAssertEqual(table.actionID(at: 0), ActionID("like"))
        XCTAssertEqual(table.blockID(at: 0), BlockID("heart"))
    }

    /// Same rule as `.action(_:)` and `.renderID(_:)`: the outermost modifier wins.
    func testOutermostAnimationWinsWhenStacked() {
        let node = heart().animation(.pulse(scale: 1.2), trigger: 1).animation(.pulse(scale: 2), trigger: 9)
        XCTAssertEqual(flatten(node, itemID: "a").animation(at: 0)?.animation, .pulse(scale: 2))
    }

    func testPropertiesMapToTransformKeyPaths() {
        XCTAssertEqual(NodeAnimation.Property.scale.keyPath, "transform.scale")
        XCTAssertEqual(NodeAnimation.Property.opacity.keyPath, "opacity")
        XCTAssertEqual(NodeAnimation.Property.translationX.keyPath, "transform.translation.x")
        XCTAssertEqual(NodeAnimation.Property.translationY.keyPath, "transform.translation.y")
        XCTAssertEqual(NodeAnimation.Property.rotation.keyPath, "transform.rotation.z")
    }

    func testPulseIsAScaleRoundTrip() {
        let pulse = NodeAnimation.pulse(scale: 1.5, duration: 0.4)
        XCTAssertEqual(pulse.property, .scale)
        XCTAssertEqual(pulse.values, [1, 1.5, 1])
        XCTAssertNil(pulse.keyTimes)
        XCTAssertEqual(pulse.duration, 0.4)
    }
}
#endif
