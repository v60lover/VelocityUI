// HotCodeStreamStoreTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@testable import VelocityUI

/// VelocityUI-oz5q.7: streaming a hot code block's body into per-line raster tiles, one off-main
/// tree-sitter parse per line-seal event, a plain partial tail, and adaptive defer for large
/// blocks. Full 400-line on-device residency/perf coverage is VelocityUI-oz5q.9's job; these are
/// the unit-level mechanics: tile lifecycle, parse-call counting, stale-result rejection, and
/// theme invalidation.
@MainActor
final class HotCodeStreamStoreTests: XCTestCase {
    private let font = VFontDescriptor(size: 16, weight: 0, family: "Menlo")
    private let theme = Theme.defaultLight
    private let registry = HighlightRegistry()

    private func measure(_ d: TextDescriptor, _ width: CGFloat) -> CGSize {
        TextMeasurementContext().measure(d, width: width)
    }

    /// Flattens a chunked delivery into one image for assertions that predate chunking (byte
    /// comparisons, y-band crops across the whole sealed height) -- same helper production uses to
    /// persist one bitmap into the cold cache once a block leaves the hot streaming path.
    private func composedSealed(_ content: CodeBodyLayerContent, scale: CGFloat) -> CGImage? {
        HotCodeStreamStore.composeFullImage(
            CodeBodyLayerContent(chunks: content.chunks, tailImage: nil, tailSize: .zero), scale: scale
        )?.image
    }

    private func pixelBytes(of image: CGImage) -> Data? {
        let w = image.width, h = image.height
        guard w > 0, h > 0,
              let ctx = CGContext(
                data: nil, width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        return Data(bytes: data, count: w * h * 4)
    }

    /// Counts observer events by kind — the production counters the acceptance criteria require.
    /// `@unchecked Sendable`: `eventObserver` is declared `@Sendable` on `HotCodeStreamStore.append`
    /// to match the production observer convention, but `append` only ever invokes it inline on
    /// `@MainActor`, never from the off-main parse `Task` -- single-actor access in practice.
    private final class EventCounter: @unchecked Sendable {
        var parseCalls = 0
        var sealedLineTiles = 0
        var partialLines = 0

        func observe(_ kind: CodeStreamEventKind) {
            switch kind {
            case .parseCall: parseCalls += 1
            case .sealedLineTileRasterized: sealedLineTiles += 1
            case .partialLineRasterized: partialLines += 1
            }
        }
    }

    // MARK: - splitSealedAndTail: pure helper edge cases

    func testSplitSealedAndTail_NoNewline_AllTail() {
        let (sealed, tail) = HotCodeStreamStore.splitSealedAndTail("let x = 1")
        XCTAssertEqual(sealed, [])
        XCTAssertEqual(tail, "let x = 1")
    }

    func testSplitSealedAndTail_OneCompleteLine_TrailingNewline() {
        let (sealed, tail) = HotCodeStreamStore.splitSealedAndTail("let x = 1\n")
        XCTAssertEqual(sealed, ["let x = 1"])
        XCTAssertEqual(tail, "")
    }

    func testSplitSealedAndTail_TwoCompleteLinesPlusPartialTail() {
        let (sealed, tail) = HotCodeStreamStore.splitSealedAndTail("a\nb\nc")
        XCTAssertEqual(sealed, ["a", "b"])
        XCTAssertEqual(tail, "c")
    }

    func testSplitSealedAndTail_SingleNewline_OneSealedEmptyLine() {
        let (sealed, tail) = HotCodeStreamStore.splitSealedAndTail("\n")
        XCTAssertEqual(sealed, [""], "a lone newline is one sealed EMPTY line, not zero sealed lines")
        XCTAssertEqual(tail, "")
    }

    func testSplitSealedAndTail_Empty_ZeroSealedLines() {
        let (sealed, tail) = HotCodeStreamStore.splitSealedAndTail("")
        XCTAssertEqual(sealed, [])
        XCTAssertEqual(tail, "")
    }

    // MARK: - append: first line seal produces an immediate plain tile + one parse call

    func testAppend_FirstLineSeal_ProducesImmediateNonNilImageAndFiresCountersOnce() {
        let store = HotCodeStreamStore()
        let counter = EventCounter()
        let key = BlockKey(itemID: "msg", index: 0)

        let result = store.append(
            key, rawCode: "let x = 1\nlet y", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: { counter.observe($0) }, onRecolor: { _ in }
        )

        guard let image = result.content.tailImage else { return XCTFail("expected an immediate plain tail before any parse result lands") }
        XCTAssertGreaterThan(image.width, 0)
        XCTAssertGreaterThan(result.height, 0)
        XCTAssertEqual(counter.sealedLineTiles, 1, "exactly one new sealed line this call")
        XCTAssertEqual(counter.partialLines, 1, "the tail is always rasterized once per call")
        XCTAssertEqual(counter.parseCalls, 1, "one line sealed -> exactly one parse call")
    }

    // MARK: - append: tail-only growth never spawns a new parse

    func testAppend_TailOnlyGrowth_DoesNotSpawnAnotherParseCall() {
        let store = HotCodeStreamStore()
        let counter = EventCounter()
        let key = BlockKey(itemID: "msg", index: 0)

        _ = store.append(
            key, rawCode: "let x = 1\nlet y", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: { counter.observe($0) }, onRecolor: { _ in }
        )
        XCTAssertEqual(counter.parseCalls, 1)

        _ = store.append(
            key, rawCode: "let x = 1\nlet y = 2", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: { counter.observe($0) }, onRecolor: { _ in }
        )

        XCTAssertEqual(counter.parseCalls, 1, "no new line sealed -- tail-only growth must not trigger tree-sitter")
        XCTAssertEqual(counter.sealedLineTiles, 1, "no new sealed line -- the existing tile must not be re-rasterized")
        XCTAssertEqual(counter.partialLines, 2, "the tail is rasterized on every call")
    }

    // MARK: - recolor: lands asynchronously and changes the composite's pixels

    func testRecolor_LandsAsynchronously_ChangesCompositePixels() {
        let store = HotCodeStreamStore()
        let key = BlockKey(itemID: "msg", index: 0)
        let exp = expectation(description: "onRecolor fires")
        var recoloredImage: CGImage?

        let plain = store.append(
            key, rawCode: "let keyword = 1\n", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 2,
            measure: measure, eventObserver: nil,
            onRecolor: { [self] content in
                recoloredImage = composedSealed(content, scale: 2)
                exp.fulfill()
            }
        )
        guard let plainImage = composedSealed(plain.content, scale: 2) else { return XCTFail("expected a plain sealed image") }

        wait(for: [exp], timeout: 5)

        guard let recoloredImage else { return XCTFail("onRecolor must fire once the off-main parse lands") }
        XCTAssertNotEqual(
            pixelBytes(of: plainImage), pixelBytes(of: recoloredImage),
            "a Swift keyword under the default theme must render in a different color than plain text"
        )
    }

    // MARK: - byte identity: an already-colored tile is never touched by later appends

    func testColoredTile_RemainsByteIdenticalAcrossLaterAppends() {
        let store = HotCodeStreamStore()
        let key = BlockKey(itemID: "msg", index: 0)
        let exp = expectation(description: "onRecolor fires")

        _ = store.append(
            key, rawCode: "let keyword = 1\n", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 2,
            measure: measure, eventObserver: nil,
            onRecolor: { _ in exp.fulfill() }
        )
        wait(for: [exp], timeout: 5)

        // Crop the first line's row band out of the composite right after recolor landed.
        let afterRecolor = store.append(
            key, rawCode: "let keyword = 1\nsecond", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 2,
            measure: measure, eventObserver: nil, onRecolor: { _ in }
        )
        guard let imageA = composedSealed(afterRecolor.content, scale: 2) else { return XCTFail("expected a sealed image") }
        let lineHeightPixels = Int((font.uiFont.lineHeight * 2).rounded())
        guard let firstLineBandA = imageA.cropping(to: CGRect(x: 0, y: 0, width: imageA.width, height: min(lineHeightPixels, imageA.height))) else {
            return XCTFail("expected a croppable first-line band")
        }

        // Append several more lines -- the colored first line's pixels must not move/change.
        let later = store.append(
            key, rawCode: "let keyword = 1\nsecond\nthird\nfourth", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 2,
            measure: measure, eventObserver: nil, onRecolor: { _ in }
        )
        guard let imageB = composedSealed(later.content, scale: 2),
              let firstLineBandB = imageB.cropping(to: CGRect(x: 0, y: 0, width: imageA.width, height: min(lineHeightPixels, imageB.height)))
        else { return XCTFail("expected a croppable first-line band after later appends") }

        XCTAssertEqual(
            pixelBytes(of: firstLineBandA), pixelBytes(of: firstLineBandB),
            "the first line's tile was already colored -- later, unrelated appends must never touch it"
        )
    }

    // MARK: - adaptive defer: stops spawning parses past the threshold

    func testAdaptiveDefer_StopsSpawningParsesPastThreshold() {
        let store = HotCodeStreamStore(adaptiveDeferLineThreshold: 3)
        let counter = EventCounter()
        let key = BlockKey(itemID: "msg", index: 0)

        var rawCode = ""
        for lineNumber in 0..<8 {
            rawCode += "line\(lineNumber)\n"
            _ = store.append(
                key, rawCode: rawCode, font: font, theme: theme, themeGeneration: 0,
                languageID: .swift, highlightRegistry: registry, scale: 1,
                measure: measure, eventObserver: { counter.observe($0) }, onRecolor: { _ in }
            )
        }

        XCTAssertEqual(
            counter.parseCalls, 3,
            "parse calls must stop increasing once the sealed-line count crosses the threshold (3)"
        )
        XCTAssertEqual(counter.sealedLineTiles, 8, "deferred mode still appends a cheap plain tile per new sealed line")
    }

    // MARK: - theme change: invalidates and rebuilds every tile

    func testThemeGenerationChange_RebuildsAllTilesFromScratch() {
        let store = HotCodeStreamStore()
        let counter = EventCounter()
        let key = BlockKey(itemID: "msg", index: 0)

        _ = store.append(
            key, rawCode: "one\ntwo\n", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: { counter.observe($0) }, onRecolor: { _ in }
        )
        XCTAssertEqual(counter.sealedLineTiles, 2)

        // Same content, new theme generation -- every already-sealed line must be re-tiled.
        _ = store.append(
            key, rawCode: "one\ntwo\n", font: font, theme: .defaultDark, themeGeneration: 1,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: { counter.observe($0) }, onRecolor: { _ in }
        )

        XCTAssertEqual(counter.sealedLineTiles, 4, "a theme change must rebuild every previously-sealed line's tile, not reuse the old-theme pixels")
    }

    // MARK: - evict: tears down only the given key

    func testEvict_TearsDownOnlyGivenKey() {
        let store = HotCodeStreamStore()
        let counterA = EventCounter()
        let counterB = EventCounter()
        let keyA = BlockKey(itemID: "msg", index: 0)
        let keyB = BlockKey(itemID: "msg", index: 1)

        _ = store.append(
            keyA, rawCode: "a\n", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: { counterA.observe($0) }, onRecolor: { _ in }
        )
        _ = store.append(
            keyB, rawCode: "b\n", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: { counterB.observe($0) }, onRecolor: { _ in }
        )

        store.evict([keyA])

        // A fresh append for keyA after eviction must behave like a brand-new key (full rebuild).
        _ = store.append(
            keyA, rawCode: "a\n", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: { counterA.observe($0) }, onRecolor: { _ in }
        )
        XCTAssertEqual(counterA.sealedLineTiles, 2, "keyA was evicted -- the next append must re-tile from scratch, not reuse a torn-down entry")
    }

    // MARK: - evict: cancels the in-flight parse so a remount under the same key can't be colored stale

    func testEvict_CancelsInFlightParse_StaleResultNeverAppliesAfterRemount() {
        let store = HotCodeStreamStore()
        let key = BlockKey(itemID: "msg", index: 0)
        var staleRecolorDeliveries = 0

        _ = store.append(
            key, rawCode: "let keyword = 1\n", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil,
            onRecolor: { _ in staleRecolorDeliveries += 1 }
        )
        // Evict immediately -- must cancel the parse this append just spawned before it can land.
        store.evict([key])

        // Remount under the same key right away, before any stale completion could fire.
        let exp = expectation(description: "the new generation's own recolor fires")
        var recoloredAfterRemount: CGImage?
        _ = store.append(
            key, rawCode: "second\n", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil,
            onRecolor: { [self] content in
                recoloredAfterRemount = composedSealed(content, scale: 1)
                exp.fulfill()
            }
        )
        wait(for: [exp], timeout: 5)

        XCTAssertEqual(staleRecolorDeliveries, 0, "the evicted key's cancelled parse must never deliver onto the remounted entry")
        XCTAssertNotNil(recoloredAfterRemount, "the new generation must still receive its own recolor")
    }

    // MARK: - scale change: invalidates and rebuilds every tile, mirroring the theme-change contract

    func testScaleChange_RebuildsAllTilesFromScratch() {
        let store = HotCodeStreamStore()
        let counter = EventCounter()
        let key = BlockKey(itemID: "msg", index: 0)

        _ = store.append(
            key, rawCode: "one\ntwo\n", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: { counter.observe($0) }, onRecolor: { _ in }
        )
        XCTAssertEqual(counter.sealedLineTiles, 2)

        // Same content and theme, different display scale -- pixels rasterized at the old scale
        // are wrong at the new one, so every already-sealed line must be re-tiled.
        _ = store.append(
            key, rawCode: "one\ntwo\n", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 2,
            measure: measure, eventObserver: { counter.observe($0) }, onRecolor: { _ in }
        )

        XCTAssertEqual(counter.sealedLineTiles, 4, "a scale change must rebuild every previously-sealed line's tile, not reuse the old-scale pixels")
    }

    // MARK: - finalize: past adaptive defer, spawns exactly one final parse off the caller's thread

    func testFinalize_PastAdaptiveDefer_SpawnsExactlyOneFinalParseAndColorizesEverything() {
        let store = HotCodeStreamStore(adaptiveDeferLineThreshold: 2)
        let counter = EventCounter()
        let key = BlockKey(itemID: "msg", index: 0)

        var rawCode = ""
        for lineNumber in 0..<5 {
            rawCode += "let keyword\(lineNumber) = \(lineNumber)\n"
            _ = store.append(
                key, rawCode: rawCode, font: font, theme: theme, themeGeneration: 0,
                languageID: .swift, highlightRegistry: registry, scale: 1,
                measure: measure, eventObserver: { counter.observe($0) }, onRecolor: { _ in }
            )
        }
        XCTAssertEqual(counter.parseCalls, 2, "defer must have already stopped intermediate parses")

        let exp = expectation(description: "finalize's single parse lands")
        var finalImage: CGImage?
        let result = store.finalize(
            key, rawCode: rawCode, font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: { counter.observe($0) },
            onRecolor: { [self] content in
                finalImage = composedSealed(content, scale: 1)
                exp.fulfill()
            }
        )
        XCTAssertTrue(result.needsAsyncColorization, "the deferred lines were never colorized -- finalize must still colorize them")
        guard let plainImage = composedSealed(result.content, scale: 1) else { return XCTFail("finalize must return sealed pixels synchronously without blocking on the parse") }

        wait(for: [exp], timeout: 5)
        XCTAssertEqual(counter.parseCalls, 3, "closing the fence spawns exactly one final parse regardless of defer")
        guard let finalImage else { return XCTFail("expected a final colorized delivery") }
        XCTAssertNotEqual(
            pixelBytes(of: plainImage), pixelBytes(of: finalImage),
            "\"let\" is a Swift keyword under the default theme -- the deferred lines (never colorized while hot) must actually be recolored by finalize's parse, not just re-delivered as the same plain bitmap"
        )
    }

    // MARK: - finalize: a large uncolored range delivers across bounded chunks, not one MainActor turn

    func testFinalize_LargeUncoloredRange_DeliversAcrossMultipleChunkedCallbacks() {
        let store = HotCodeStreamStore(adaptiveDeferLineThreshold: 1)
        let key = BlockKey(itemID: "msg", index: 0)

        var rawCode = ""
        for lineNumber in 0..<90 {
            rawCode += "let v\(lineNumber) = \(lineNumber)\n"
        }
        _ = store.append(
            key, rawCode: rawCode, font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil, onRecolor: { _ in }
        )
        // All 90 sealed lines above are still plain -- defer engaged after the first.

        var deliveryCount = 0
        let exp = expectation(description: "the chunked recolor sequence completes")
        _ = store.finalize(
            key, rawCode: rawCode, font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil,
            onRecolor: { _ in
                deliveryCount += 1
                // 90 lines exceeds one chunk's line budget -- if this ever regresses to one
                // synchronous callback covering the whole range, this count collapses to 1.
                if deliveryCount >= 2 { exp.fulfill() }
            }
        )
        wait(for: [exp], timeout: 5)
        XCTAssertGreaterThanOrEqual(deliveryCount, 2, "90 lines must colorize across multiple bounded chunks, not one MainActor turn")
    }

    // MARK: - isFullyColorized: false on every intermediate chunk, true only on the last

    /// Regression for the production bug where the `FeedScrollView+Items.swift` caller evicted
    /// the streaming entry as soon as the FIRST chunked `onRecolor` delivery landed: for a
    /// 90-line block chunked at 40 lines/turn, that dropped the last 50 lines' colorization
    /// (their continuation's `deliverColorRuns` found the entry already gone and silently
    /// returned). `isFullyColorized` is the fix's gating API -- this asserts its contract
    /// directly: false for every delivery except the one that actually finishes the range.
    func testIsFullyColorized_FalseUntilLastChunk_TrueOnFinalDelivery() {
        let store = HotCodeStreamStore(adaptiveDeferLineThreshold: 1)
        let key = BlockKey(itemID: "msg", index: 0)

        var rawCode = ""
        for lineNumber in 0..<90 {
            rawCode += "let v\(lineNumber) = \(lineNumber)\n"
        }
        _ = store.append(
            key, rawCode: rawCode, font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil, onRecolor: { _ in }
        )
        // All 90 sealed lines above are still plain -- defer engaged after the first.

        var isFullyColorizedAtEachDelivery: [Bool] = []
        let exp = expectation(description: "the chunked recolor sequence completes")
        _ = store.finalize(
            key, rawCode: rawCode, font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil,
            onRecolor: { [weak store] _ in
                guard let store else { return }
                let isFinal = store.isFullyColorized(key)
                isFullyColorizedAtEachDelivery.append(isFinal)
                if isFinal { exp.fulfill() }
            }
        )
        wait(for: [exp], timeout: 5)

        XCTAssertGreaterThanOrEqual(
            isFullyColorizedAtEachDelivery.count, 2,
            "90 lines at a 40-line chunk budget must deliver at least twice before completing"
        )
        XCTAssertEqual(
            isFullyColorizedAtEachDelivery.dropLast(), Array(repeating: false, count: isFullyColorizedAtEachDelivery.count - 1),
            "every delivery except the last must report incomplete colorization"
        )
        XCTAssertEqual(isFullyColorizedAtEachDelivery.last, true, "the delivery that finishes the range must report complete colorization")
    }

    /// Mirrors the fixed production call site: only evict once `isFullyColorized` is true. Proves
    /// that gating eviction this way (instead of the old unconditional per-callback evict) lets
    /// every line in a 90-line, past-adaptive-defer block reach its colorized tile -- including
    /// lines well past the first 40-line chunk, which the original bug never colorized.
    func testGatedEvictOnFullColorization_AllNinetyLinesEventuallyColorize() {
        let store = HotCodeStreamStore(adaptiveDeferLineThreshold: 1)
        let key = BlockKey(itemID: "msg", index: 0)

        var rawCode = ""
        for lineNumber in 0..<90 {
            rawCode += "let v\(lineNumber) = \(lineNumber)\n"
        }
        _ = store.append(
            key, rawCode: rawCode, font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil, onRecolor: { _ in }
        )

        var lastImage: CGImage?
        let exp = expectation(description: "final (fully-colorized) delivery lands")
        let result = store.finalize(
            key, rawCode: rawCode, font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil,
            onRecolor: { [self] content in
                lastImage = composedSealed(content, scale: 1)
                if store.isFullyColorized(key) {
                    store.evict([key])
                    exp.fulfill()
                }
            }
        )
        guard let plainImage = composedSealed(result.content, scale: 1) else { return XCTFail("expected plain synchronous sealed pixels") }
        wait(for: [exp], timeout: 5)
        guard let finalImage = lastImage else { return XCTFail("expected a final colorized delivery") }

        // Crop a band around line ~70 of 90 (90 sealed lines + 1 empty tail = 91 rows stacked) --
        // well past the first 40-line chunk, the exact region the original unconditional-evict
        // bug never colorized. Uses a height *fraction* rather than an assumed fixed line height,
        // since the measured per-line height isn't guaranteed to equal `font.uiFont.lineHeight`.
        XCTAssertEqual(plainImage.height, finalImage.height, "colorizing a tile must never change its measured size")
        let totalRows: CGFloat = 91
        let bandStartY = Int(CGFloat(finalImage.height) * (65.0 / totalRows))
        let bandEndY = Int(CGFloat(finalImage.height) * (75.0 / totalRows))
        let bandHeight = bandEndY - bandStartY
        guard bandHeight > 0, bandEndY <= finalImage.height,
              let plainBand = plainImage.cropping(to: CGRect(x: 0, y: bandStartY, width: plainImage.width, height: bandHeight)),
              let coloredBand = finalImage.cropping(to: CGRect(x: 0, y: bandStartY, width: finalImage.width, height: bandHeight))
        else { return XCTFail("expected a croppable band around line 70") }

        XCTAssertNotEqual(
            pixelBytes(of: plainBand), pixelBytes(of: coloredBand),
            "line 89 (past the first 40-line chunk) must be colorized once colorization completes -- this is exactly what the unconditional-evict-on-first-callback bug never delivered"
        )
    }

    // MARK: - Performance: per-seal cost and per-chunk allocation stay flat as the block grows

    /// A monolithic O(sealed height) recomposite (the bug this chunking model replaces) would make
    /// each `append` call that seals a new line cost proportional to how many lines have already
    /// sealed -- late-stream seals in a long block would take many times longer than early ones, and
    /// the single sealed bitmap would grow without bound. Chunking bounds both: every seal only
    /// recomposites at most `chunkLineBudget` lines (the still-growing hot chunk, plus at most one
    /// newly-frozen chunk), and every frozen chunk's own pixel buffer stays the same fixed size
    /// regardless of total block length.
    ///
    /// Streams `adaptiveDeferLineThreshold: 0` so only the very first line seal spawns an off-main
    /// parse (every later seal is deferred) -- this isolates the synchronous append/recomposite cost
    /// this test measures from unrelated Task-spawn overhead.
    func testStreaming_PerSealCostAndChunkAllocationStayFlatAsBlockGrows() {
        let store = HotCodeStreamStore(adaptiveDeferLineThreshold: 0)
        let key = BlockKey(itemID: "msg", index: 0)
        let scale: CGFloat = 1
        // +5 past an exact chunk multiple so the final chunk is a genuine still-growing hot chunk,
        // not another full frozen one -- keeps `dropLast()` below unambiguous.
        let totalLines = 32 * HotCodeStreamStore.chunkLineBudget + 5

        var rawCode = ""
        var perLineNanoseconds: [UInt64] = []
        perLineNanoseconds.reserveCapacity(totalLines)
        var lastContent: CodeBodyLayerContent?

        for lineNumber in 0..<totalLines {
            rawCode += "let v\(lineNumber) = \(lineNumber)\n"
            let start = DispatchTime.now().uptimeNanoseconds
            let result = store.append(
                key, rawCode: rawCode, font: font, theme: theme, themeGeneration: 0,
                languageID: .swift, highlightRegistry: registry, scale: scale,
                measure: measure, eventObserver: nil, onRecolor: { _ in }
            )
            let end = DispatchTime.now().uptimeNanoseconds
            perLineNanoseconds.append(end - start)
            lastContent = result.content
        }

        guard let content = lastContent else { return XCTFail("expected a final delivery") }
        let frozenChunks = content.chunks.dropLast() // last chunk is still the growing hot chunk
        XCTAssertGreaterThanOrEqual(frozenChunks.count, 30, "512 lines at a 16-line budget must freeze at least 30 chunks")

        // Bounded allocation: every frozen chunk's own composite is the same fixed size (bounded by
        // chunkLineBudget lines), never growing with how many lines came before it.
        guard let firstChunkHeight = frozenChunks.first?.size.height, firstChunkHeight > 0 else {
            return XCTFail("expected a non-empty first frozen chunk")
        }
        for chunk in frozenChunks {
            XCTAssertEqual(
                chunk.size.height, firstChunkHeight, accuracy: 0.5,
                "every frozen chunk must be the same bounded size regardless of how many lines sealed before it -- a growing chunk height would mean the O(sealed height) recomposite this bead removes is still happening"
            )
        }

        // Flat per-seal cost: median cost of an early window of seals vs. a late window, after a
        // warmup window to let allocator/caches settle. A monolithic recomposite would make the late
        // window many times slower (proportional to sealedHeight, ~16x more sealed lines by the late
        // window here); the chunked model keeps both windows close, within noise.
        func median(_ values: [UInt64]) -> Double {
            let sorted = values.sorted()
            let mid = sorted.count / 2
            return sorted.count % 2 == 0
                ? Double(sorted[mid - 1] + sorted[mid]) / 2
                : Double(sorted[mid])
        }
        let warmupLines = 4 * HotCodeStreamStore.chunkLineBudget
        let windowSize = 4 * HotCodeStreamStore.chunkLineBudget
        let earlyWindow = Array(perLineNanoseconds[warmupLines..<(warmupLines + windowSize)])
        let lateWindow = Array(perLineNanoseconds[(totalLines - windowSize)...])
        let earlyMedian = median(earlyWindow)
        let lateMedian = median(lateWindow)

        XCTAssertLessThan(
            lateMedian, earlyMedian * 5,
            "median per-seal MainActor time late in a 512-line stream (\(lateMedian)ns) must stay within a small "
            + "constant factor of the early-stream median (\(earlyMedian)ns), not scale with total sealed lines"
        )
    }

    // MARK: - tail size fix: tail frame size is tail's own tight width, not block maxWidth

    func testAppend_ShortTailAfterLongSealedLine_TailSizeIsTailsOwnTightWidth() {
        let store = HotCodeStreamStore()
        let key = BlockKey(itemID: "msg", index: 0)

        // Long sealed line + short tail in one call. The sealed line's width will be set as maxWidth.
        let result = store.append(
            key,
            rawCode: "let aVeryLongVariableNameThatMakesThisLineWide = 12345678\nx",
            font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil, onRecolor: { _ in }
        )

        // The tail ("x") must have a width strictly less than the sealed line's width.
        XCTAssertLessThan(
            result.content.tailSize.width, result.content.sealedSize.width,
            "tail size must be the tail's own tight width, not inherited from the sealed line's maxWidth"
        )
        XCTAssertGreaterThan(result.content.tailSize.width, 0, "the tail 'x' must have non-zero width")
    }

    func testAppend_ShortTailAfterLongSealedLine_OnRecolorDeliversTailAtItsOwnTightWidth_NotBlockMaxWidth() {
        let store = HotCodeStreamStore()
        let key = BlockKey(itemID: "msg", index: 0)
        let exp = expectation(description: "onRecolor delivers with fixed tail size")

        _ = store.append(
            key,
            rawCode: "let aVeryLongVariableNameThatMakesThisLineWide = 12345678\nx",
            font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil,
            onRecolor: { content in
                // The delivered content's tail size must also be strictly less than sealed size.
                XCTAssertLessThan(
                    content.tailSize.width, content.sealedSize.width,
                    "onRecolor must deliver the tail at its own tight width, not block maxWidth"
                )
                XCTAssertGreaterThan(content.tailSize.width, 0, "the tail 'x' must have non-zero width in the recolor delivery")
                exp.fulfill()
            }
        )

        wait(for: [exp], timeout: 5)
    }

    func testAppend_TailGrowsWhileParseInFlight_DeliveredTailSizeMatchesLatestTail_NotStale() {
        let store = HotCodeStreamStore()
        let key = BlockKey(itemID: "msg", index: 0)
        let exp = expectation(description: "onRecolor fires with the latest tail size")
        var expectedTailSize: CGSize = .zero

        // First append: long sealed line + short tail, spawns the ONLY off-main parse for this
        // key -- its own `onRecolor` is what fires when the parse lands (a second append with no
        // newly-sealed line never spawns its own parse, so a closure passed there would be dead
        // code and this expectation would never fulfill).
        _ = store.append(
            key,
            rawCode: "let aVeryLongVariableNameThatMakesThisLineWide = 12345678\nx",
            font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil,
            onRecolor: { content in
                // The delivered tail size must match the LATEST append's tail ("xyz"), not the first one's ("x").
                XCTAssertEqual(content.tailSize, expectedTailSize, "delivered tail size must match the latest appended tail")
                exp.fulfill()
            }
        )

        // Immediately append again with the tail extended, before the parse from the first append lands.
        // Both appends are synchronous MainActor calls, so this completes before the async parse task runs.
        let result2 = store.append(
            key,
            rawCode: "let aVeryLongVariableNameThatMakesThisLineWide = 12345678\nxyz",
            font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil, onRecolor: { _ in }
        )
        expectedTailSize = result2.content.tailSize

        wait(for: [exp], timeout: 5)
    }

    func testContentForKey_ReflectsLatestAppendedTailSize_AcrossRepeatedCalls() {
        let store = HotCodeStreamStore()
        let key = BlockKey(itemID: "msg", index: 0)

        // Append once with a short tail.
        let result = store.append(
            key,
            rawCode: "let aVeryLongVariableNameThatMakesThisLineWide = 12345678\nx",
            font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil, onRecolor: { _ in }
        )

        // Call content(for:) twice in a row (simulating a viewport exit/re-entry re-fetch).
        let content1 = store.content(for: key)
        let content2 = store.content(for: key)

        guard let content1, let content2 else { return XCTFail("expected non-nil content from both calls") }

        // Both calls must return the identical tailSize.
        XCTAssertEqual(content1.tailSize, content2.tailSize, "repeated content(for:) calls must return the same tail size")

        // And it must match the tailSize returned from the append call.
        XCTAssertEqual(content1.tailSize, result.content.tailSize, "content(for:) must return the tail size from the most recent append")
    }

    func testAppend_TrailingNewline_TailImageNilAndTailSizeZeroWidthWithLineHeight() {
        let store = HotCodeStreamStore()
        let key = BlockKey(itemID: "msg", index: 0)

        // Append code ending in a newline — the tail is empty.
        let result = store.append(
            key,
            rawCode: "let x = 1\n",
            font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil, onRecolor: { _ in }
        )

        // When the tail is empty, tailImage must be nil, width must be zero, but height must reflect a line height.
        XCTAssertNil(result.content.tailImage, "an empty tail must have no image")
        XCTAssertEqual(result.content.tailSize.width, 0, "an empty tail must have zero width")
        XCTAssertGreaterThan(result.content.tailSize.height, 0, "an empty tail must still have a line-height height")
    }

    func testAppend_ScaleGreaterThanOne_TailSizeStaysTightNotBlockWidth_WithRoundingTolerance() {
        let store = HotCodeStreamStore()
        let key = BlockKey(itemID: "msg", index: 0)

        // Same long sealed line + short tail setup as test 1, but at a non-1 display scale.
        let result = store.append(
            key,
            rawCode: "let aVeryLongVariableNameThatMakesThisLineWide = 12345678\nx",
            font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 2,
            measure: measure, eventObserver: nil, onRecolor: { _ in }
        )

        // The tail must still be strictly narrower than the sealed line's width, even at scale 2.
        XCTAssertLessThan(
            result.content.tailSize.width, result.content.sealedSize.width,
            "at scale 2, tail size must remain the tail's own tight width, not block maxWidth"
        )
        XCTAssertGreaterThan(result.content.tailSize.width, 0, "the tail 'x' must have non-zero width at scale 2")
    }

    // MARK: - ink guard: the rasterized bitmap (and therefore the scrollable content width) is
    // wider than the bare typographic measure, so the last glyph's ink isn't shaved by a canvas
    // that stops exactly at the layout advance.

    func testAppend_SealedLineWidth_IncludesInkRightGuard_NotJustTypographicMeasure() {
        let store = HotCodeStreamStore()
        let key = BlockKey(itemID: "msg", index: 0)
        let line = "let bold = \"text\""

        let descriptor = makeCodeTextDescriptor(
            lines: [line][...], colorRuns: [LineColorRuns(runs: [])], font: font, theme: theme
        )
        let typographicWidth = measure(descriptor, .greatestFiniteMagnitude).width

        let result = store.append(
            key, rawCode: line + "\n", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil, onRecolor: { _ in }
        )

        XCTAssertGreaterThanOrEqual(
            result.content.sealedSize.width, typographicWidth + codeInkRightGuard - 0.5,
            "the sealed tile's width must include the ink guard, not stop exactly at the typographic advance"
        )
    }

    /// The scroll-boundary width (`CodeBodyLayerContent.totalSize.width`) must match the widest
    /// tile's guarded width -- otherwise the guard pixels exist in the bitmap but horizontal
    /// scroll can never reach far enough to reveal them.
    func testAppend_TotalSizeWidth_MatchesGuardedTileWidth_ScrollCanReachIt() {
        let store = HotCodeStreamStore()
        let key = BlockKey(itemID: "msg", index: 0)
        let line = "let aVeryLongLineNeedingTheInkGuardToRevealItsLastCharacter = 1"

        let result = store.append(
            key, rawCode: line + "\n", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil, onRecolor: { _ in }
        )

        XCTAssertEqual(
            result.content.totalSize.width, result.content.sealedSize.width,
            "with no tail content, the scrollable content width must equal the sealed (guarded) tile width"
        )
        guard let chunkImage = result.content.chunks.last?.image else {
            return XCTFail("expected a rasterized chunk image")
        }
        XCTAssertEqual(
            CGFloat(chunkImage.width), result.content.totalSize.width, accuracy: 0.5,
            "the composited chunk's own pixel width must match the content width the scroll boundary uses"
        )
    }

    // MARK: - VelocityUI-ln1g.9.3: stranded-entry cap (VelocityUI-whsy)

    private func appendMinimal(_ store: HotCodeStreamStore, _ key: BlockKey) {
        _ = store.append(
            key, rawCode: "x\n", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil, onRecolor: { _ in }
        )
    }

    func testUpdateWindow_EntryInsideWindow_NeverEvictedByCapSweep_EvenAsOldestAndStranded() {
        let store = HotCodeStreamStore(strandedEntryCap: 1)
        let protectedKey = BlockKey(itemID: "msg", index: 0)
        let strandedA = BlockKey(itemID: "msg", index: 1)
        let strandedB = BlockKey(itemID: "msg", index: 2)

        // protectedKey is touched first (oldest by lastTouched) -- proves the window check
        // wins over recency, not just "happens to be newest".
        appendMinimal(store, protectedKey)
        appendMinimal(store, strandedA)
        appendMinimal(store, strandedB)

        store.updateWindow([protectedKey])

        XCTAssertNotNil(store.content(for: protectedKey), "an entry inside the declared window must never be evicted by the cap sweep, no matter how old")
    }

    func testUpdateWindow_StrandedEntriesBeyondCap_EvictedOldestFirst() {
        let store = HotCodeStreamStore(strandedEntryCap: 1)
        let keyA = BlockKey(itemID: "msg", index: 0)
        let keyB = BlockKey(itemID: "msg", index: 1)
        let keyC = BlockKey(itemID: "msg", index: 2)

        appendMinimal(store, keyA)
        appendMinimal(store, keyB)
        appendMinimal(store, keyC)

        store.updateWindow([]) // nothing protected -- all three are stranded

        XCTAssertNil(store.content(for: keyA), "oldest stranded entry must be evicted first once the cap is exceeded")
        XCTAssertNil(store.content(for: keyB), "second-oldest stranded entry must also be evicted -- only 1 may survive under cap 1")
        XCTAssertNotNil(store.content(for: keyC), "most-recently-touched stranded entry must survive under the cap")
    }

    func testUpdateWindow_CapSweepEviction_CancelsInFlightParse_NoStaleRecolorDelivery() {
        let store = HotCodeStreamStore(strandedEntryCap: 1)
        let keyA = BlockKey(itemID: "msg", index: 0)
        let keyB = BlockKey(itemID: "msg", index: 1)
        var staleDeliveries = 0

        _ = store.append(
            keyA, rawCode: "let keyword = 1\n", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil,
            onRecolor: { _ in staleDeliveries += 1 }
        )
        appendMinimal(store, keyB)

        store.updateWindow([]) // keyA is oldest and stranded -- evicted under cap 1

        let exp = expectation(description: "keyB's own recolor still lands")
        _ = store.append(
            keyB, rawCode: "let keyword = 2\n", font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil,
            onRecolor: { _ in exp.fulfill() }
        )
        wait(for: [exp], timeout: 5)

        XCTAssertEqual(staleDeliveries, 0, "keyA's cancelled parse must never deliver after its cap-sweep eviction")
    }

    func testHandleMemoryPressure_DropsStrandedRegardlessOfCap_KeepsWindowedEntry() {
        let store = HotCodeStreamStore(strandedEntryCap: 10) // cap never triggers via updateWindow
        let windowed = BlockKey(itemID: "msg", index: 0)
        let strandedA = BlockKey(itemID: "msg", index: 1)
        let strandedB = BlockKey(itemID: "msg", index: 2)

        appendMinimal(store, windowed)
        appendMinimal(store, strandedA)
        appendMinimal(store, strandedB)
        store.updateWindow([windowed]) // below cap -- nothing evicted yet, just declares the window

        store.handleMemoryPressure()

        XCTAssertNil(store.content(for: strandedA), "memory pressure must drop stranded entries even when the cap alone would not have")
        XCTAssertNil(store.content(for: strandedB), "memory pressure must drop stranded entries even when the cap alone would not have")
        XCTAssertNotNil(store.content(for: windowed), "memory pressure must never drop an entry inside the declared window")
    }

    func testUpdateWindow_BelowCap_EvictsNothing() {
        let store = HotCodeStreamStore(strandedEntryCap: 3)
        let keyA = BlockKey(itemID: "msg", index: 0)
        let keyB = BlockKey(itemID: "msg", index: 1)

        appendMinimal(store, keyA)
        appendMinimal(store, keyB)

        store.updateWindow([]) // 2 stranded entries, cap is 3 -- nothing to evict

        XCTAssertNotNil(store.content(for: keyA), "below the cap, nothing should be evicted")
        XCTAssertNotNil(store.content(for: keyB), "below the cap, nothing should be evicted")
    }

    // MARK: - VelocityUI-ln1g.9.2: bounded chunk residency

    func testDeliverColorRuns_ReleasesFrozenChunkTiles_KeepsHotTailTiles() {
        let store = HotCodeStreamStore()
        let key = BlockKey(itemID: "msg", index: 0)
        let exp = expectation(description: "colorization completes")
        var finalContent: CodeBodyLayerContent?

        var rawCode = ""
        for lineNumber in 0..<40 {
            rawCode += "let v\(lineNumber) = \(lineNumber)\n"
        }

        _ = store.finalize(
            key, rawCode: rawCode, font: font, theme: theme, themeGeneration: 0,
            languageID: .swift, highlightRegistry: registry, scale: 1,
            measure: measure, eventObserver: nil,
            onRecolor: { [weak store] content in
                guard let store else { return }
                if store.isFullyColorized(key) {
                    finalContent = content
                    exp.fulfill()
                }
            }
        )
        wait(for: [exp], timeout: 5)

        guard let content = finalContent else { return XCTFail("expected final colorized delivery") }

        // Frozen chunks' per-line tiles are released after sealing and colorizing
        XCTAssertEqual(store._tileIsResident(for: key, lineIndex: 0), false, "line 0 in first frozen chunk must have its tile released")
        XCTAssertEqual(store._tileIsResident(for: key, lineIndex: 15), false, "line 15 in first frozen chunk must have its tile released")

        // Hot tail tiles (if any) remain resident
        if let hotStart = store._hotChunkStartIndex(for: key), hotStart < 40 {
            XCTAssertEqual(store._tileIsResident(for: key, lineIndex: hotStart), true, "hot chunk's lines must keep their tiles resident")
        }

        // Composite is valid (frozen chunks composed correctly despite tile release)
        let composed = composedSealed(content, scale: 1)
        XCTAssertNotNil(composed, "composed sealed image must exist")
        if let img = composed {
            XCTAssertGreaterThan(img.width, 0)
            XCTAssertGreaterThan(img.height, 0)
        }
    }

    func testCodeBodyChunk_IdentityMatchesThemeScaleAndLineRange() {
        let store = HotCodeStreamStore()
        let key = BlockKey(itemID: "msg", index: 0)
        let themeGen = 7
        let scale: CGFloat = 2

        var rawCode = ""
        for lineNumber in 0..<20 {
            rawCode += "let v\(lineNumber) = \(lineNumber)\n"
        }

        let result = store.append(
            key, rawCode: rawCode, font: font, theme: theme, themeGeneration: themeGen,
            languageID: .swift, highlightRegistry: registry, scale: scale,
            measure: measure, eventObserver: nil, onRecolor: { _ in }
        )

        guard !result.content.chunks.isEmpty else { return XCTFail("expected at least one frozen chunk") }
        let firstChunk = result.content.chunks[0]

        guard let identity = firstChunk.identity else { return XCTFail("expected first chunk to have identity") }

        XCTAssertEqual(
            identity.contentIdentity,
            CodeBodyRasterIdentity(themeGeneration: themeGen, scale: scale),
            "chunk identity must match the block's theme generation and scale"
        )
        XCTAssertEqual(
            identity.tileRange,
            TileRange(lowerBound: 0, upperBound: 16),
            "first chunk's tile range must match its line range (chunkLineBudget)"
        )
    }

}
#endif
