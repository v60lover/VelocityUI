// BlockReuseTests.swift

import XCTest
import Foundation
import CoreGraphics
@testable import VelocityUI

/// Covers VelocityUI-0wi (hybrid reuse Phase A): the pure block model, per-block diff, and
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

    private func identifiedTextBlock(
        id: String, index: Int, content: String, lifecycle: BlockLifecycle
    ) -> Block {
        let blockID = BlockID(id)
        let fragment = Fragment(
            id: index,
            blockID: blockID,
            content: .text(textDescriptor(content)),
            frame: CGRect(x: 0, y: 0, width: 300, height: 20)
        )
        return Block(
            key: BlockKey(itemID: "msg", blockID: blockID),
            fragment: fragment,
            layout: ResolvedLayout(totalFrame: fragment.frame),
            lifecycle: lifecycle
        )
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

    // MARK: - Acceptance 1: Block/BlockKey/BlockDiff wrap existing vocabulary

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

    // MARK: - Acceptance 3: diff (VelocityUI-k8qe generalized this to split at a `frontier`
    // argument instead of hard-coding "only previous.count-1 can be hot" — see BlockDiff.swift's
    // doc. `frontier: new.count - 1` reproduces the original single-hot-tail model exactly.)

    func testDiff_AllBlocksSealedAndIdentical_AllUnchanged() {
        let previous = [textBlock(index: 0, content: "a"), textBlock(index: 1, content: "b")]
        let new = [textBlock(index: 0, content: "a"), textBlock(index: 1, content: "b")]
        let d = diff(previous: previous, new: new, frontier: new.count)
        XCTAssertEqual(d.unchanged, [0, 1])
        XCTAssertEqual(d.sealedChanged, [])
        XCTAssertEqual(d.volatile, new.count..<new.count, "frontier == new.count means the volatile range is empty")
    }

    func testDiff_TrailingBlockAtFrontier_ReportsVolatile() {
        let previous = [textBlock(index: 0, content: "frozen"), textBlock(index: 1, content: "grow")]
        let new = [textBlock(index: 0, content: "frozen"), textBlock(index: 1, content: "growing more")]
        let d = diff(previous: previous, new: new, frontier: new.count - 1)
        XCTAssertEqual(d.unchanged, [0])
        XCTAssertEqual(d.sealedChanged, [])
        XCTAssertEqual(d.volatile, 1..<2)
    }

    // MARK: - VelocityUI-mpz0: identity-aware lifecycle diff

    func testIdentityDiff_InsertBeforeHotParagraph_MovesAndReusesIt() {
        let previous = [
            identifiedTextBlock(id: "paragraph", index: 0, content: "sealed", lifecycle: .sealed),
            identifiedTextBlock(id: "hot", index: 1, content: "growing", lifecycle: .hot),
        ]
        let next = [
            identifiedTextBlock(id: "title", index: 0, content: "inserted", lifecycle: .sealed),
            identifiedTextBlock(id: "paragraph", index: 1, content: "sealed", lifecycle: .sealed),
            identifiedTextBlock(id: "hot", index: 2, content: "growing", lifecycle: .hot),
        ]

        let result = diff(previous: previous, new: next)

        XCTAssertEqual(result.inserted, [0])
        XCTAssertEqual(result.moved, [BlockMatch(previousIndex: 0, newIndex: 1), BlockMatch(previousIndex: 1, newIndex: 2)])
        XCTAssertEqual(result.updated, [])
        XCTAssertEqual(result.volatile, 2..<3)
    }

    func testIdentityDiff_MovePreservesKeyAndExplicitLifecycle() {
        let previous = [
            identifiedTextBlock(id: "a", index: 0, content: "A", lifecycle: .sealed),
            identifiedTextBlock(id: "hot", index: 1, content: "live", lifecycle: .hot),
        ]
        let next = [
            identifiedTextBlock(id: "hot", index: 0, content: "live", lifecycle: .hot),
            identifiedTextBlock(id: "a", index: 1, content: "A", lifecycle: .sealed),
        ]

        let result = diff(previous: previous, new: next)

        XCTAssertEqual(result.moved, [BlockMatch(previousIndex: 1, newIndex: 0), BlockMatch(previousIndex: 0, newIndex: 1)])
        XCTAssertEqual(next[0].key, previous[1].key)
        XCTAssertEqual(next[0].lifecycle, .hot)
    }

    func testIdentityDiff_SameIDWithNewContentIsUpdated() {
        let previous = [identifiedTextBlock(id: "paragraph", index: 0, content: "old", lifecycle: .sealed)]
        let next = [identifiedTextBlock(id: "paragraph", index: 0, content: "new", lifecycle: .sealed)]

        let result = diff(previous: previous, new: next)

        XCTAssertEqual(result.updated, [0])
        XCTAssertTrue(result.reused.isEmpty)
        XCTAssertTrue(result.moved.isEmpty)
    }

    func testIdentityDiff_RemovedIDIsReportedOnce() {
        let previous = [
            identifiedTextBlock(id: "keep", index: 0, content: "A", lifecycle: .sealed),
            identifiedTextBlock(id: "remove", index: 1, content: "B", lifecycle: .sealed),
        ]
        let next = [identifiedTextBlock(id: "keep", index: 0, content: "A", lifecycle: .sealed)]

        let result = diff(previous: previous, new: next)

        XCTAssertEqual(result.removed, [previous[1].key])
    }

    func testIdentityDiff_LifecycleIsPerBlockWhenSealedBlockFollowsHotBlock() {
        let previous = [identifiedTextBlock(id: "hot", index: 0, content: "live", lifecycle: .hot)]
        let next = [
            identifiedTextBlock(id: "hot", index: 0, content: "live", lifecycle: .hot),
            identifiedTextBlock(id: "non-text-placeholder", index: 1, content: "fixed", lifecycle: .sealed),
        ]

        let result = diff(previous: previous, new: next)

        XCTAssertEqual(result.hot, [0])
        XCTAssertEqual(result.inserted, [1])
        XCTAssertFalse(result.hot.contains(1))
    }

    func testIdentityDiff_DuplicateOrMissingIDsUseConservativePositionalFallback() {
        let duplicate = BlockID("duplicate")
        let fragment = textFragment(index: 0, content: "same")
        let duplicated = Block(
            key: BlockKey(itemID: "msg", blockID: duplicate),
            fragment: Fragment(id: 0, blockID: duplicate, content: fragment.content, frame: fragment.frame),
            layout: .placeholder,
            lifecycle: .sealed
        )
        let result = diff(previous: [duplicated, duplicated], new: [duplicated, duplicated])

        XCTAssertEqual(result.unchanged, [0])
        XCTAssertTrue(result.moved.isEmpty)
        XCTAssertTrue(result.removed.isEmpty)
    }

    func testPositionalFallback_PreservesExplicitHotTextBesideUnidentifiedImage() {
        let previous = [
            identifiedTextBlock(id: "sealed", index: 0, content: "fixed", lifecycle: .sealed),
            imageBlock(index: 1, hash: 1),
            identifiedTextBlock(id: "hot", index: 2, content: "growing", lifecycle: .hot),
        ]
        let next = [
            identifiedTextBlock(id: "sealed", index: 0, content: "fixed", lifecycle: .sealed),
            imageBlock(index: 1, hash: 1),
            identifiedTextBlock(id: "hot", index: 2, content: "growing further", lifecycle: .hot),
        ]

        let result = diff(previous: previous, new: next)

        XCTAssertEqual(result.hot, [2])
        XCTAssertEqual(result.volatile, 2..<3)
        XCTAssertEqual(result.reused, [BlockMatch(previousIndex: 0, newIndex: 0), BlockMatch(previousIndex: 1, newIndex: 1)])
        XCTAssertFalse(result.hot.contains(1), "an unidentified image must not displace explicit hot-text lifecycle metadata")
    }

    func testDiff_NewBlockSpawnedBeforeFrontier_DetectsSealedChanged() {
        let previous = [textBlock(index: 0, content: "frozen"), textBlock(index: 1, content: "final content")]
        let new = [
            textBlock(index: 0, content: "frozen"),
            textBlock(index: 1, content: "final content, now closed out"),
            textBlock(index: 2, content: ""),
        ]
        let d = diff(previous: previous, new: new, frontier: new.count - 1)
        XCTAssertEqual(d.unchanged, [0])
        XCTAssertEqual(d.sealedChanged, [1])
        XCTAssertEqual(d.volatile, 2..<3)
    }

    func testDiff_SealedBlockChanges_ReportedAsSealedChangedNotUnchanged() {
        // The sealed prefix [0, frontier) IS still compared against `previous` (unlike the hot
        // region, which is never compared at all) — an out-of-model edit to already-sealed
        // content must still be caught, not silently classified as unchanged.
        let previous = [textBlock(index: 0, content: "a"), textBlock(index: 1, content: "b")]
        let new = [textBlock(index: 0, content: "a-EDITED"), textBlock(index: 1, content: "b")]
        let d = diff(previous: previous, new: new, frontier: new.count)
        XCTAssertEqual(d.unchanged, [1], "Index 1 (truly unchanged) must still be reported")
        XCTAssertEqual(d.sealedChanged, [0], "Index 0 differing must be reported, not silently trusted as unchanged")
    }

    func testDiff_FrontierZero_EverythingVolatileEvenIfIdentical() {
        // frontier 0 means nothing is sealed yet — the hot region is never compared/trusted for
        // reuse, so even byte-identical content must stay volatile (always re-rendered), never
        // frozen. This is the sealed/hot contract itself, not an edge-case bug.
        let previous = [textBlock(index: 0, content: "a")]
        let new = [textBlock(index: 0, content: "a")]
        let d = diff(previous: previous, new: new, frontier: 0)
        XCTAssertEqual(d.unchanged, [])
        XCTAssertEqual(d.sealedChanged, [])
        XCTAssertEqual(d.volatile, 0..<1)
    }

    // MARK: - T1: volatile region block-COUNT changes across a diff step (grow / shrink)

    /// The volatile region can gain blocks in one step (a paragraph re-segments into a multi-item
    /// list) — `diff` must still report `volatile == frontier..<new.count` and classify the
    /// stable sealed prefix correctly, even though `new.count != previous.count`.
    func testDiff_VolatileRegionGrows_ParagraphToListInOneStep() {
        let previous = [
            textBlock(index: 0, content: "sealed zero"),
            textBlock(index: 1, content: "sealed one"),
            textBlock(index: 2, content: "a paragraph that will become a list"),
        ]
        let new = [
            textBlock(index: 0, content: "sealed zero"),
            textBlock(index: 1, content: "sealed one"),
            textBlock(index: 2, content: "- item one"),
            textBlock(index: 3, content: "- item two"),
        ]
        let frontier = 2
        let d = diff(previous: previous, new: new, frontier: frontier)

        XCTAssertEqual(d.unchanged, [0, 1], "the stable sealed prefix must be reported unchanged")
        XCTAssertEqual(d.sealedChanged, [])
        XCTAssertEqual(d.volatile, frontier..<new.count,
            "volatile must span the new, LARGER tail — split is by frontier, not by a fixed count")
        XCTAssertEqual(d.volatile.count, 2, "the volatile region grew from 1 block to 2")
    }

    /// The volatile region can also lose blocks in one step (a two-row table collapses into a
    /// single paragraph) — same split-at-frontier contract, shrink direction. Also exercises a
    /// sealed-prefix block that genuinely changed (`sealedChanged`), alongside one that didn't
    /// (`unchanged`), to prove the sealed-prefix classification is independent of what happens to
    /// the volatile region's block count.
    func testDiff_VolatileRegionShrinks_TableToParagraphInOneStep() {
        let previous = [
            textBlock(index: 0, content: "sealed zero"),
            textBlock(index: 1, content: "sealed one OLD"),
            textBlock(index: 2, content: "| a | b |"),
            textBlock(index: 3, content: "| 1 | 2 |"),
        ]
        let new = [
            textBlock(index: 0, content: "sealed zero"),
            textBlock(index: 1, content: "sealed one NEW"),
            textBlock(index: 2, content: "actually just a paragraph now"),
        ]
        let frontier = 2
        let d = diff(previous: previous, new: new, frontier: frontier)

        XCTAssertEqual(d.unchanged, [0], "index 0 is genuinely unchanged")
        XCTAssertEqual(d.sealedChanged, [1], "index 1 differs from previous and must be reported sealedChanged")
        XCTAssertEqual(d.volatile, frontier..<new.count,
            "volatile must span the new, SMALLER tail — split is by frontier, not by a fixed count")
        XCTAssertEqual(d.volatile.count, 1, "the volatile region shrank from 2 blocks to 1")
    }
}
