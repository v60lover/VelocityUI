// OffscreenStreamingMountTests.swift

#if canImport(UIKit)
import XCTest
import os
@testable import VelocityUI

/// An answer that streams while offscreen must fill in once the user scrolls down to it, even
/// though the first visible item (a long earlier answer) never changes.
@MainActor
final class OffscreenStreamingMountTests: XCTestCase {
    private struct Message: Identifiable, Sendable {
        let id: Int
        var parser: IncrementalMarkdownParser
    }

    private func makeFeed(
        events: OSAllocatedUnfairLock<[RasterDiagnosticsEvent]>
    ) -> FeedScrollView<Message> {
        let observer = RasterDiagnosticsObserver { event in events.withLock { $0.append(event) } }
        let feed = FeedScrollView<Message>(
            environment: RenderEnvironment(rasterDiagnosticsObserver: observer),
            frame: CGRect(x: 0, y: 0, width: 390, height: 800)
        )
        feed.cellBuilder = { message in
            VStackNode(alignment: .leading, spacing: 4) { message.parser.renderNodes }
        }
        return feed
    }

    private func words(_ label: String, count: Int) -> String {
        (0..<count).map { "\(label)\($0)" }.joined(separator: " ")
    }

    private func chunks() -> [String] {
        var result = ["# Streaming answer heading\n\n"]
        for paragraph in 0..<4 { result.append("Rollback paragraph \(paragraph). " + words("w", count: 40) + "\n\n") }
        let longLine = words("long", count: 3_000)
        var cursor = longLine.startIndex
        while cursor < longLine.endIndex {
            let next = longLine.index(cursor, offsetBy: 200, limitedBy: longLine.endIndex) ?? longLine.endIndex
            result.append(String(longLine[cursor..<next]))
            cursor = next
        }
        return result
    }

    private func codeChunks() -> [String] {
        var result = ["## Stage 1\n\n", "Intro prose before the fence. " + words("p", count: 20) + "\n\n", "```swift\n"]
        for line in 0..<250 { result.append("let value\(line) = compute(\(line), \"token\(line)\") // line \(line)\n") }
        result.append("```\n\n")
        result.append("Trailing prose. " + words("t", count: 20) + "\n\n")
        return result
    }

    private func fencedMarkdown(fences: Int, lines: Int) -> String {
        (0..<fences).map { fence in
            "Prose before fence \(fence). " + words("p", count: 10) + "\n\n```swift\n"
                + (0..<lines).map { "let v\($0) = compute(\($0), \"t\($0)\") // fence \(fence)\n" }.joined()
                + "```\n\n"
        }.joined()
    }

    private func settle(_ feed: FeedScrollView<Message>, until done: () -> Bool, seconds: Double = 10) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while ContinuousClock.now < deadline {
            feed.layoutSubviews()
            await feed.pipeline.waitForCurrentPrefetch()
            if done() { return true }
            await Task.yield()
        }
        return false
    }

    func testAnswerStreamedOffscreenFillsInWhenUserScrollsToIt() async throws {
        try await runOffscreenStream(chunks())
    }

    func testCodeAnswerStreamedOffscreenFillsInWhenUserScrollsToIt() async throws {
        try await runOffscreenStream(codeChunks())
    }

    func testManyLargeFencesStreamedOffscreenFillIn() async throws {
        var result: [String] = []
        for fence in 0..<8 {
            result.append("Prose before fence \(fence). " + words("p", count: 10) + "\n\n```swift\n")
            for line in stride(from: 0, to: 220, by: 20) {
                result.append((line..<line + 20).map { "let v\($0) = compute(\($0)) // fence \(fence)\n" }.joined())
            }
            result.append("```\n\n")
        }
        try await runOffscreenStream(result)
    }

    /// The no-entry repair measures and commits layout only; rasters are left to the demand-scoped
    /// repair that follows once the entry exists.
    func testNoEntryRepairCommitsLayoutWithoutRasterizingFragments() async throws {
        let environment = RenderEnvironment()
        let pipeline = RenderPipeline(
            textPool: environment.textPool, layoutCache: environment.layoutCache,
            imageActor: environment.imageActor, frozenBitmapStore: environment.frozenBitmapStore,
            highlightRegistry: environment.highlightRegistry
        )
        var parser = IncrementalMarkdownParser()
        parser.append(fencedMarkdown(fences: 6, lines: 220))
        let table = flatten(VStackNode(alignment: .leading, spacing: 4) { parser.renderNodes }, itemID: 1)
        let range = WorkingRange(capacity: 4)
        await pipeline.repairArtifacts(
            indices: [0], workingRange: range, tables: [table], availableWidth: 390, scale: 3,
            fragmentIDsByIndex: [:], isTableCurrent: { _ in true }
        )
        let entry = try XCTUnwrap(range.entry(at: 0), "Layout must commit")
        XCTAssertGreaterThan(entry.fragments.count, 6)
        let ordinals = table.leafOrdinals()
        for fragment in entry.fragments {
            let key = canonicalBlockKey(boxedItemID: table.itemID, fragment: fragment, logicalOrdinal: ordinals[fragment.id] ?? fragment.id)
            XCTAssertNil(environment.frozenBitmapStore.bitmap(for: key), "No-entry repair must not rasterize fragment \(fragment.id)")
        }
    }

    func testNoEntryRepairOfReplacedTableDoesNotCommit() async throws {
        let environment = RenderEnvironment()
        let pipeline = RenderPipeline(
            textPool: environment.textPool, layoutCache: environment.layoutCache,
            imageActor: environment.imageActor, frozenBitmapStore: environment.frozenBitmapStore,
            highlightRegistry: environment.highlightRegistry
        )
        let table = flatten(VStackNode { TextNode("Some text") }, itemID: 1)
        let range = WorkingRange(capacity: 4)
        await pipeline.repairArtifacts(
            indices: [0], workingRange: range, tables: [table], availableWidth: 390, scale: 3,
            fragmentIDsByIndex: [:], isTableCurrent: { _ in false }
        )
        XCTAssertNil(range.entry(at: 0))
    }

    private func runOffscreenStream(_ streamChunks: [String]) async throws {
        let events = OSAllocatedUnfairLock<[RasterDiagnosticsEvent]>(initialState: [])
        let feed = makeFeed(events: events)

        var first = IncrementalMarkdownParser()
        for paragraph in 0..<40 { first.append("Earlier answer paragraph \(paragraph). " + words("e", count: 60) + "\n\n") }
        var user = IncrementalMarkdownParser()
        user.append("Follow-up question")
        var messages = [Message(id: 0, parser: first)]
        feed.items = messages
        let settled = await settle(feed) { feed._workingRangeMissCount(from: 0, to: 1) == 0 }
        XCTAssertTrue(settled, "Precondition: the earlier answer must measure")

        // Reading position: inside the tall earlier answer, so it stays the first visible item.
        feed.contentOffset = CGPoint(x: 0, y: 300)
        feed.layoutSubviews()

        var answer = IncrementalMarkdownParser()
        answer.append("Answer starts")
        messages += [Message(id: 1, parser: user), Message(id: 2, parser: answer)]
        feed.items = messages
        feed.layoutSubviews()
        XCTAssertEqual(feed._lastVisibleRange.lowerBound, 0)
        XCTAssertNil(feed._cellLayer(at: 2), "Precondition: the streaming answer starts offscreen")

        for chunk in streamChunks {
            answer.append(chunk)
            messages[2] = Message(id: 2, parser: answer)
            feed.items = messages
            feed.layoutSubviews()
            XCTAssertEqual(feed._lastVisibleRange.lowerBound, 0, "The earlier answer stays the leading item")
            await Task.yield()
        }

        let bottom = max(0, feed.contentSize.height - feed.bounds.height)
        feed.contentOffset = CGPoint(x: 0, y: bottom)
        let filled = await settle(feed) {
            !feed._debugFragments(at: 2).isEmpty && feed._debugIsContentRevealed(at: 2)
        }
        let mounts = events.withLock { $0.compactMap { event -> String? in
            if case .emptyLayoutMount(let index, let visible) = event { return "emptyLayoutMount(\(index), gradient: \(visible))" }
            return nil
        } }
        print("OFFSCREEN_MOUNT events=\(mounts) fragments=\(feed._debugFragments(at: 2).count) "
            + "pending=\(feed._pendingFragmentIndicesCount) missing=\(feed._workingRangeMissCount(from: 2, to: 3))")
        XCTAssertTrue(filled, "An answer streamed offscreen must commit fragments and reveal content once scrolled to")
        await drainFeedWork(feed)
    }
}
#endif
