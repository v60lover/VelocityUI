// BlockReuseTests.swift

import XCTest
import Foundation
import CoreGraphics
@_spi(Diagnostics) @testable import VelocityUI

/// Covers VelocityUI-0wi (hybrid reuse Phase A): the pure block model and
/// reuseDecision. Runs without UIKit.
final class BlockReuseTests: XCTestCase {

    // MARK: - Fixture builders

    private func contentHash(_ content: String) -> Int {
        var hasher = Hasher()
        hasher.combine(content)
        return hasher.finalize()
    }

    private func textDescriptor(_ content: String) -> TextDescriptor {
        let hash = contentHash(content)
        return TextDescriptor(
            content: content,
            font: VFontDescriptor(size: 16, weight: 0),
            color: VColorDescriptor(red: 0, green: 0, blue: 0, alpha: 1),
            lineLimit: nil,
            lineBreakMode: 0,
            layoutHash: hash,
            appearanceHash: hash
        )
    }

    private func textFragment(index: Int, content: String, width: CGFloat = 300) -> Fragment {
        Fragment(id: index, content: .text(textDescriptor(content)), frame: CGRect(x: 0, y: 0, width: width, height: 20))
    }

    private func textBlock(itemID: String = "msg", index: Int, content: String, width: CGFloat = 300) -> Block {
        let fragment = textFragment(index: index, content: content, width: width)
        return Block(key: BlockKey(itemID: itemID, index: index), fragment: fragment, layout: ResolvedLayout(totalFrame: fragment.frame))
    }

    private func imageBlock(itemID: String = "msg", index: Int, hash: Int) -> Block {
        let desc = ImageDescriptor(url: nil, aspectRatio: 1, contentMode: 0, cornerRadius: 0, layoutHash: hash, appearanceHash: hash)
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let fragment = Fragment(id: index, content: .image(desc), frame: frame)
        return Block(key: BlockKey(itemID: itemID, index: index), fragment: fragment, layout: ResolvedLayout(totalFrame: frame))
    }

    private func geometryBlock(itemID: String = "msg", index: Int) -> Block {
        let frame = CGRect(x: 0, y: 0, width: 50, height: 50)
        let fragment = Fragment(id: index, content: .geometry, frame: frame)
        return Block(key: BlockKey(itemID: itemID, index: index), fragment: fragment, layout: ResolvedLayout(totalFrame: frame))
    }

    // MARK: - Acceptance 1: Block/BlockKey wrap existing vocabulary

    func testBlock_WrapsTextFragmentAndResolvedLayout() {
        let fragment = textFragment(index: 0, content: "hello")
        let layout = ResolvedLayout(totalFrame: fragment.frame)
        let block = Block(key: BlockKey(itemID: "msg", index: 0), fragment: fragment, layout: layout)

        guard case .text(let descriptor) = block.fragment.content else {
            return XCTFail("Block must wrap the ORIGINAL FragmentContent.text case, not a parallel enum")
        }
        XCTAssertEqual(descriptor.content, "hello")
        XCTAssertEqual(block.layout.totalFrame, layout.totalFrame)
        XCTAssertEqual(block.width, fragment.frame.width)
    }

    func testBlock_WrapsImageAndGeometryFragmentContent_NoParallelEnum() {
        let image = imageBlock(index: 0, hash: 5)
        guard case .image = image.fragment.content else {
            return XCTFail("Block must wrap FragmentContent.image directly")
        }
        let geometry = geometryBlock(index: 1)
        guard case .geometry = geometry.fragment.content else {
            return XCTFail("Block must wrap FragmentContent.geometry directly")
        }
    }

    func testBlock_ContentHash_ReflectsDescriptorHashes_GeometryIsConstant() {
        let a = textBlock(index: 0, content: "same")
        let b = textBlock(index: 0, content: "same")
        XCTAssertEqual(a.contentHash, b.contentHash, "Equal text content must produce equal contentHash")

        let c = textBlock(index: 0, content: "different")
        XCTAssertNotEqual(a.contentHash, c.contentHash, "Different text content must produce different contentHash")

        let g1 = geometryBlock(index: 2)
        let g2 = geometryBlock(index: 3)
        XCTAssertEqual(g1.contentHash, g2.contentHash, "Geometry blocks carry no descriptor to hash — always diff-equivalent")
    }

    func testBlockKey_IdentityIgnoresContent() {
        let key = BlockKey(itemID: "msg", index: 0)
        let a = Block(key: key, fragment: textFragment(index: 0, content: "v1"), layout: .placeholder)
        let b = Block(key: key, fragment: textFragment(index: 0, content: "v2, much longer than v1"), layout: .placeholder)
        XCTAssertEqual(a.key, b.key, "BlockKey identity persists across content growth — it is not content-derived")
        XCTAssertNotEqual(a.contentHash, b.contentHash, "...but contentHash still tracks the content change")
    }

    func testBlockKey_ExplicitIDSurvivesSiblingInsertionAndContentChanges() {
        let stable = BlockID("paragraph")
        let before = BlockKey(itemID: "msg", blockID: stable)
        let after = BlockKey(itemID: "msg", blockID: stable)
        XCTAssertEqual(before, after)
        XCTAssertNotEqual(before, BlockKey(itemID: "msg", index: 3))
    }

    // MARK: - Acceptance 2: reuseDecision

    func testReuseDecision_SameID_ReturnsInPlace() {
        XCTAssertEqual(reuseDecision(oldID: "msg-1", newID: "msg-1"), .inPlace)
    }

    func testReuseDecision_DifferentID_ReturnsPool() {
        XCTAssertEqual(reuseDecision(oldID: "msg-1", newID: "msg-2"), .pool)
    }

    func testReuseDecision_NilOldID_ReturnsPool() {
        let oldID: String? = nil
        XCTAssertEqual(reuseDecision(oldID: oldID, newID: "msg-1"), .pool)
    }

    func testReuseDecision_ComposesWithAnyHashableItemID() {
        // NodeTable.itemID is AnyHashable, not a concrete type — reuseDecision must compose
        // directly with that vocabulary (it is generic over Hashable, not AnyHashable-specific).
        let old: AnyHashable = "msg-1"
        XCTAssertEqual(reuseDecision(oldID: old, newID: AnyHashable("msg-1")), .inPlace)
        XCTAssertEqual(reuseDecision(oldID: old, newID: AnyHashable("msg-2")), .pool)
    }

    func testReuseDecision_ScrollFeedNeverProducesInPlace() {
        // A pure scroll/image feed: every new visible id differs from whatever occupied the
        // slot before — reuseDecision must always return .pool for that pattern.
        let slotHistory: [String] = ["a", "b", "c", "d"]
        for i in 1..<slotHistory.count {
            XCTAssertEqual(reuseDecision(oldID: slotHistory[i - 1], newID: slotHistory[i]), .pool)
        }
    }
}
