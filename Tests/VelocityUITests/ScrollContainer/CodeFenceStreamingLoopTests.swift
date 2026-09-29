// CodeFenceStreamingLoopTests.swift

#if canImport(UIKit)
import XCTest
import os
@testable import VelocityUI

/// Streaming several big fences must not re-measure and re-draw every fence on every token.
/// Before the fix: ~160 whole-item measures, ~140 full code-body rasters and a crash by fence 7.
@MainActor
final class CodeFenceStreamingLoopTests: XCTestCase {
    private struct Message: Identifiable, Sendable {
        let id: Int
        var parser: IncrementalMarkdownParser
    }

    private struct Counters {
        var retokenizes = 0
        var recomputedLayouts = 0
    }

    private nonisolated static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Int(info.phys_footprint) / 1_000_000 : 0
    }

    private func fenceChunks(fences: Int, lines: Int) -> [String] {
        var out: [String] = []
        for fence in 0..<fences {
            out.append("### Stage \(fence)\n\nProse before the fence \(fence).\n\n```swift\n")
            for i in 0..<lines { out.append("let value\(i) = compute(\(i), scale: \(i % 7)) // fence \(fence) step \(i)\n") }
            out.append("```\n\n")
        }
        return out
    }

    /// Streams `fences` fences into one visible answer, following the tail, and returns the
    /// counters, the peak process footprint (MB) and whether the last fence ended up painted.
    private func stream(fences: Int, lines: Int) async -> (Counters, Int, Bool, RenderEnvironment) {
        let counters = OSAllocatedUnfairLock(initialState: Counters())
        let environment = RenderEnvironment(
            codeBodyRetokenizeObserver: { counters.withLock { $0.retokenizes += 1 } },
            rasterDiagnosticsObserver: RasterDiagnosticsObserver { event in
                if case .layoutResolved(_, true) = event { counters.withLock { $0.recomputedLayouts += 1 } }
            }
        )
        let peak = OSAllocatedUnfairLock(initialState: 0)
        let sampler = Thread {
            while !Thread.current.isCancelled {
                let mb = Self.footprintMB()
                peak.withLock { $0 = max($0, mb) }
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        sampler.start()
        defer { sampler.cancel() }

        let feed = FeedScrollView<Message>(environment: environment, frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        feed.cellBuilder = { message in VStackNode(alignment: .leading, spacing: 4) { message.parser.renderNodes } }
        var parser = IncrementalMarkdownParser()
        var user = IncrementalMarkdownParser()
        user.append("Question")
        var messages = [Message(id: 0, parser: user), Message(id: 1, parser: parser)]
        feed.items = messages
        feed.layoutSubviews()
        var count = 0
        for chunk in fenceChunks(fences: fences, lines: lines) {
            parser.append(chunk)
            messages[1] = Message(id: 1, parser: parser)
            feed.items = messages
            feed.contentOffset = CGPoint(x: 0, y: max(0, feed.contentSize.height - feed.bounds.height))
            feed.layoutSubviews()
            count += 1
            if count % 4 == 0 { await Task.yield() }
        }
        feed.contentOffset = CGPoint(x: 0, y: max(0, feed.contentSize.height - feed.bounds.height))
        var painted = false
        for _ in 0..<40 where !painted {
            feed.layoutSubviews()
            await feed.pipeline.waitForCurrentPrefetch()
            await Task.yield()
            painted = feed._workingRangeMissCount(from: 1, to: 2) == 0 && !feed._debugFragments(at: 1).isEmpty
        }
        await drainFeedWork(feed)
        return (counters.withLock { $0 }, peak.withLock { $0 }, painted, environment)
    }

    func testManyBigFencesStreamWithoutRepeatedWholeItemWork() async {
        let fences = 8
        let (counters, peakMB, painted, _) = await stream(fences: fences, lines: 220)
        print("FENCE_LOOP \(counters) peakMB=\(peakMB)")
        XCTAssertTrue(painted, "The streamed answer must commit fragments")
        XCTAssertLessThanOrEqual(counters.retokenizes, fences, "A fence is tokenized at most once: \(counters)")
        XCTAssertLessThanOrEqual(counters.recomputedLayouts, fences * 2, "Whole-item measures must not run per token: \(counters)")
        XCTAssertLessThan(peakMB, 250, "Code rasters must not pile up while streaming")
    }

    /// Ten tall fences stream in: no stored image is taller than one tile, the stores stay inside
    /// their budgets, and a fence is not tokenized once per token.
    func testManyTallFencesKeepStoredBitmapsTileSized() async {
        let fences = 10
        let (counters, peakMB, painted, environment) = await stream(fences: fences, lines: 260)
        print("FENCE_TILES \(counters) peakMB=\(peakMB) frozen=\(environment.frozenBitmapStore.currentByteTotal) visible=\(environment.visibleBlockStore.currentByteTotal)")
        XCTAssertTrue(painted)
        let largest = (environment.frozenBitmapStore.debugImageSnapshot().refs + environment.visibleBlockStore.debugImageSnapshot().refs)
            .map(\.bytes).max() ?? 0
        XCTAssertLessThanOrEqual(largest, 4 * 1024 * 1024, "a code body is never stored as one big bitmap (largest \(largest) bytes)")
        XCTAssertLessThanOrEqual(environment.frozenBitmapStore.currentByteTotal, 16 * 1024 * 1024 + 4 * 1024 * 1024)
        XCTAssertLessThanOrEqual(counters.retokenizes, fences * 4, "Fences are not re-tokenized in a loop: \(counters)")
        XCTAssertLessThan(peakMB, 200)
    }

    /// The boundary pass draws only the leading tile of a tall fence, so nothing near the size of
    /// a whole-body bitmap is stored for it.
    func testBoundaryPassDrawsOnlyLeadingTileOfTallCodeBody() async throws {
        let retokenizes = OSAllocatedUnfairLock(initialState: 0)
        let store = FrozenBitmapStore()
        let pipeline = RenderPipeline(
            textPool: TextMeasurementPool(), layoutCache: LayoutCache(), imageActor: ImageActor(),
            frozenBitmapStore: store, highlightRegistry: HighlightRegistry(),
            codeBodyRetokenizeObserver: { retokenizes.withLock { $0 += 1 } }
        )
        let big = (0..<220).map { "let v\($0) = compute(\($0))" }.joined(separator: "\n")
        let bigTable = flatten(VStackNode { CodeBlockNode(language: "swift", rawCode: big, blockID: BlockID("big")) }, itemID: 1)
        let smallTable = flatten(VStackNode { CodeBlockNode(language: "swift", rawCode: "let x = 1", blockID: BlockID("small")) }, itemID: 2)
        let range = WorkingRange(capacity: 4)
        await pipeline.onIndexBoundary(
            warmRange: 0..<2, leadingIndex: 0, workingRange: range, tables: [bigTable, smallTable], availableWidth: 390, scale: 3
        )
        await pipeline.waitForCurrentPrefetch()
        XCTAssertNotNil(range.entry(at: 0), "Layout of the big fence must commit")
        XCTAssertNotNil(range.entry(at: 1))
        XCTAssertEqual(retokenizes.withLock { $0 }, 2, "One tokenize per body: leading tile plus the small body")
        XCTAssertLessThan(store.currentByteTotal, 4 * 1024 * 1024, "No whole-body bitmap is stored: \(store.currentByteTotal)")
    }
}
#endif
