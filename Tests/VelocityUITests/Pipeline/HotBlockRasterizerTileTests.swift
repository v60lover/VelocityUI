// HotBlockRasterizerTileTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@testable import VelocityUI

@MainActor
final class HotBlockRasterizerTileTests: XCTestCase {

    // MARK: - Fixtures

    private func makeDescriptor(
        content: String,
        fontSize: CGFloat = 15,
        lineLimit: Int? = nil,
        lineBreakMode: NSLineBreakMode = .byWordWrapping,
        runs: [TextRun] = [],
        leadingBarColor: VColorDescriptor? = nil,
        leadingBarWidth: CGFloat = 0,
        leadingBarGap: CGFloat = 0
    ) -> TextDescriptor {
        TextDescriptor(
            content: content,
            font: VFontDescriptor(size: fontSize, weight: 0),
            color: VColorDescriptor(red: 0, green: 0, blue: 0, alpha: 1),
            lineLimit: lineLimit,
            lineBreakMode: lineBreakMode.rawValue,
            runs: runs,
            leadingBarColor: leadingBarColor,
            leadingBarWidth: leadingBarWidth,
            leadingBarGap: leadingBarGap,
            layoutHash: 0,
            appearanceHash: 0
        )
    }

    /// A tile budget of about `rows` pixel rows at `width`/`scale`, forcing many tile seams.
    private func smallBudget(width: CGFloat, scale: CGFloat, rows: Int) -> Int {
        Int(width * scale) * 4 * rows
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

    /// Largest per-channel difference; `Int.max` when the sizes differ.
    private func maxChannelDelta(_ a: CGImage, _ b: CGImage) -> Int {
        guard let lhs = pixelBytes(of: a), let rhs = pixelBytes(of: b), lhs.count == rhs.count else { return .max }
        return zip(lhs, rhs).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
    }

    // MARK: - AC1: testSteadyAppend_KeepsPrefixTileIdentity

    /// Verifies that steady appends of " word" to a long paragraph do not re-render prefix tiles.
    /// Uses a small tile budget to force many tiles, then tracks tile identity across 20 appends.
    func testSteadyAppend_KeepsPrefixTileIdentity() {
        let width: CGFloat = 300
        let scale: CGFloat = 2
        let fontSize: CGFloat = 15

        // About 60pt tiles: the dirty span (previous last line + one line of slack) fits in 2 tiles.
        let rowsWanted = 120
        let budget = Int(width * scale) * 4 * rowsWanted
        let rasterizer = HotBlockRasterizer(maxTileByteCost: budget)

        // Build initial long single-paragraph text (no newlines, many words).
        var accumulated = "The quick brown fox jumps over the lazy dog and runs through the field "
        for _ in 0..<20 {
            accumulated += "with many words "
        }

        for _ in 0..<60 {
            accumulated += "with many words "
        }

        let descriptor = makeDescriptor(content: accumulated, fontSize: fontSize)
        _ = rasterizer.append(descriptor, width: width, scale: scale)

        // Precondition: we have several tiles from the initial render.
        XCTAssertGreaterThanOrEqual(rasterizer.tiles.count, 6, "initial long paragraph must create at least 6 tiles with small budget")

        // Now append " word" 20 times and verify prefix tiles stay identical.
        for appendIdx in 0..<20 {
            let before = rasterizer.tiles
            accumulated += " word"
            let descriptor = makeDescriptor(content: accumulated, fontSize: fontSize)
            _ = rasterizer.append(descriptor, width: width, scale: scale)

            let after = rasterizer.tiles
            XCTAssertTrue(
                rasterizer._debugLastAppendWasIncremental,
                "append \(appendIdx): must be incremental for steady single-paragraph growth"
            )

            // Check that all but the last 2 tiles have identical identity.
            for i in 0..<min(before.count - 2, after.count) {
                XCTAssertTrue(
                    after[i] === before[i],
                    "append \(appendIdx): tile \(i) identity changed, but prefix should be retained"
                )
            }

            // Redrawn area should stay small: at most ~2 tile heights.
            let maxRedrawn = 2 * Int(rasterizer.tilePointHeight * scale) * rasterizer.canvasPixelWidth + rasterizer.canvasPixelWidth
            XCTAssertLessThanOrEqual(
                rasterizer.lastRedrawnPixelArea,
                maxRedrawn,
                "append \(appendIdx): redrawn pixel area \(rasterizer.lastRedrawnPixelArea) exceeds ~2 tiles (\(maxRedrawn))"
            )
        }
    }

    // MARK: - AC2: testGiantParagraph_WalkedAndRedrawnCountsStayBounded

    /// Streams 150 appends of short words to a single paragraph at small tile budget.
    /// Verifies that walked and redrawn fragment counts stay bounded and don't grow with N.
    func testGiantParagraph_WalkedAndRedrawnCountsStayBounded() {
        let width: CGFloat = 300
        let scale: CGFloat = 2
        let fontSize: CGFloat = 15

        let rowsWanted = 20
        let budget = Int(width * scale) * 4 * rowsWanted
        let rasterizer = HotBlockRasterizer(maxTileByteCost: budget)

        var accumulated = ""
        var walkedCounts: [Int] = []
        var redrawnCounts: [Int] = []
        let warmupCount = 10
        let totalAppends = 150

        for i in 0..<totalAppends {
            accumulated += " word"
            let descriptor = makeDescriptor(content: accumulated, fontSize: fontSize)
            _ = rasterizer.append(descriptor, width: width, scale: scale)

            walkedCounts.append(rasterizer._debugLastWalkedFragmentCount)
            redrawnCounts.append(rasterizer._debugLastRedrawnFragmentCount)

            if i >= warmupCount {
                XCTAssertTrue(
                    rasterizer._debugLastAppendWasIncremental,
                    "append \(i): after warmup, all appends must be incremental"
                )
                XCTAssertLessThanOrEqual(
                    rasterizer._debugLastWalkedFragmentCount, 2,
                    "append \(i): walked fragment count must stay bounded (≤ 2)"
                )
            }
        }

        // 10pt tiles are shorter than a line, so each of the ~5 dirty tiles draws the ~4 lines
        // within band ± one line of slack. The point is a fixed bound, independent of N.
        let redrawnBound = 24

        for i in warmupCount..<totalAppends {
            XCTAssertLessThanOrEqual(
                redrawnCounts[i], redrawnBound,
                "append \(i): redrawn fragment count \(redrawnCounts[i]) exceeds bound \(redrawnBound)"
            )
        }

        let maxInWarmup = redrawnCounts[warmupCount..<60].max() ?? 0
        let maxInTail = redrawnCounts[totalAppends - 50..<totalAppends].max() ?? 0

        XCTAssertLessThanOrEqual(
            maxInTail, maxInWarmup,
            "redrawn count must not grow: max in appends 10..60 was \(maxInWarmup), max in final 50 is \(maxInTail)"
        )

        print("[ln1g] giant paragraph: \(totalAppends) appends. Walked counts: max=\(walkedCounts.max() ?? 0). Redrawn max warmup=\(maxInWarmup), tail=\(maxInTail), bound=\(redrawnBound)")
    }

    // MARK: - AC2b: testManyParagraphs_WalkedCountStaysBounded

    /// Streams 80 appends, each adding a new paragraph ("paragraph N text\n").
    /// Verifies walked fragment count stays bounded after warmup.
    func testManyParagraphs_WalkedCountStaysBounded() {
        let width: CGFloat = 300
        let scale: CGFloat = 2
        let fontSize: CGFloat = 15

        let rasterizer = HotBlockRasterizer(maxTileByteCost: smallBudget(width: width, scale: scale, rows: 40))
        var accumulated = ""
        let appendCount = 80

        for i in 0..<appendCount {
            accumulated += "paragraph \(i) text\n"
            let descriptor = makeDescriptor(content: accumulated, fontSize: fontSize)
            _ = rasterizer.append(descriptor, width: width, scale: scale)

            if i >= 10 {
                XCTAssertTrue(
                    rasterizer._debugLastAppendWasIncremental,
                    "append \(i): after warmup, multi-paragraph appends must be incremental"
                )
                XCTAssertLessThanOrEqual(
                    rasterizer._debugLastWalkedFragmentCount, 6,
                    "append \(i): walked fragment count must stay ≤ 6 (tile band + slack + trailing empty paragraph)"
                )
            }
        }
    }

    // MARK: - AC3: testTileSeams_MatchFreshRender_EmojiLigatureBidi

    /// Streams multi-part text with ligatures, emoji, Hebrew, Arabic at tiny tile budget (≈1 line per tile).
    /// Compares composited output after each append against fresh rasterizeText at each scale (2, 3).
    /// Outline glyphs must match exactly. A bitmap glyph (emoji) may differ by 1 per channel: CG
    /// resamples it differently when a canvas edge clips it, so even two fresh renders of the same
    /// line at different block heights disagree by that much.
    func testTileSeams_MatchFreshRender_EmojiLigatureBidi() {
        let width: CGFloat = 250
        let fontSize: CGFloat = 15
        let rowsWanted = 5  // About 1 line per tile
        let budget = Int(width * 2) * 4 * rowsWanted

        for (scale, emoji, tolerance) in [(CGFloat(2), "👨‍👩‍👧‍👦 ", 1), (CGFloat(3), "👨‍👩‍👧‍👦 ", 1), (CGFloat(2), "", 0), (CGFloat(3), "", 0)] {
            let rasterizer = HotBlockRasterizer(maxTileByteCost: budget)
            var accumulated = ""
            var incrementalCount = 0

            let parts: [String] = [
                "office affine waffle fi fl ",  // ligatures
                emoji,                           // ZWJ family emoji, or nothing
                "שלום עולם ",                    // Hebrew
                "مرحبا ",                       // Arabic (RTL)
                "123 456 789 ",
                "more words to wrap across tiles ",
                "and even more content here to ensure "
            ]

            for (partIdx, part) in parts.enumerated() {
                accumulated += part

                let descriptor = makeDescriptor(content: accumulated, fontSize: fontSize)
                let (height, _) = rasterizer.append(descriptor, width: width, scale: scale)

                if partIdx > 0 && rasterizer._debugLastAppendWasIncremental {
                    incrementalCount += 1
                }

                // Pixel-compare to fresh rasterizeText after each append.
                let freshDescriptor = makeDescriptor(content: accumulated, fontSize: fontSize)
                guard let freshImage = rasterizeText(freshDescriptor, size: CGSize(width: width, height: height), scale: scale) else {
                    XCTFail("scale \(scale), part \(partIdx): fresh rasterizeText failed")
                    continue
                }

                guard let composite = rasterizer.finish()?.image else {
                    XCTFail("scale \(scale), part \(partIdx): rasterizer.finish() returned nil")
                    continue
                }

                XCTAssertEqual(
                    composite.width, freshImage.width,
                    "scale \(scale), part \(partIdx): width mismatch"
                )
                XCTAssertEqual(
                    composite.height, freshImage.height,
                    "scale \(scale), part \(partIdx): height mismatch"
                )
                XCTAssertLessThanOrEqual(
                    maxChannelDelta(composite, freshImage), tolerance,
                    "scale \(scale), emoji \(!emoji.isEmpty), part \(partIdx): tiled composite differs from fresh render"
                )
            }

            XCTAssertGreaterThan(incrementalCount, 0, "scale \(scale): at least some appends should be incremental")
        }
    }

    // MARK: - AC3b: testNeutralParagraphGettingFirstStrongRTL_MatchesFreshRender

    /// Starts with neutral-only text ("123 456 789" repeated), then appends Hebrew ("שלום").
    /// This flips the base direction, affecting every line's layout. Compares to fresh rasterizeText.
    func testNeutralParagraphGettingFirstStrongRTL_MatchesFreshRender() {
        let width: CGFloat = 280
        let scale: CGFloat = 2
        let fontSize: CGFloat = 15

        let rasterizer = HotBlockRasterizer(maxTileByteCost: smallBudget(width: width, scale: scale, rows: 20))

        // Neutral-only text, should wrap to 3+ lines.
        var accumulated = String(repeating: "123 456 789 ", count: 10)

        var neutralHeight: CGFloat = 0
        do {
            let descriptor = makeDescriptor(content: accumulated, fontSize: fontSize)
            let (height, _) = rasterizer.append(descriptor, width: width, scale: scale)
            neutralHeight = height
            guard let freshImage = rasterizeText(descriptor, size: CGSize(width: width, height: height), scale: scale) else {
                XCTFail("fresh rasterizeText for neutral text failed")
                return
            }
            guard let composite = rasterizer.finish()?.image else {
                XCTFail("neutral phase: rasterizer.finish() returned nil")
                return
            }
            XCTAssertEqual(pixelBytes(of: composite), pixelBytes(of: freshImage),
                "neutral-only phase must match fresh render")
        }

        // Append RTL text ("שלום"), which flips base direction and changes layout.
        accumulated += "שלום"
        let descriptor = makeDescriptor(content: accumulated, fontSize: fontSize)
        let (finalHeight, _) = rasterizer.append(descriptor, width: width, scale: scale)

        guard let freshImage = rasterizeText(descriptor, size: CGSize(width: width, height: finalHeight), scale: scale) else {
            XCTFail("fresh rasterizeText after RTL append failed")
            return
        }

        guard let composite = rasterizer.finish()?.image else {
            XCTFail("RTL append phase: rasterizer.finish() returned nil")
            return
        }

        XCTAssertEqual(composite.width, freshImage.width, "post-RTL width mismatch")
        XCTAssertEqual(composite.height, freshImage.height, "post-RTL height mismatch")
        XCTAssertEqual(
            pixelBytes(of: composite), pixelBytes(of: freshImage),
            "neutral paragraph getting first strong RTL must match fresh render (base direction flip affects all lines)"
        )
    }

    // MARK: - AC3c: testStyledRunsSameFont_MatchFreshRender

    /// Streams text with styled runs (same base font, different colors/underline/background)
    /// across tile boundaries. Accumulates content and verifies pixel-perfect match after each append.
    func testStyledRunsSameFont_MatchFreshRender() {
        let width: CGFloat = 300
        let scale: CGFloat = 2
        let fontSize: CGFloat = 15
        let baseFont = VFontDescriptor(size: fontSize, weight: 0)
        let baseColor = VColorDescriptor(red: 0, green: 0, blue: 0, alpha: 1)

        let rasterizer = HotBlockRasterizer(maxTileByteCost: smallBudget(width: width, scale: scale, rows: 20))
        var accumulated = ""
        var incrementalCount = 0

        // Simulate styled text: part 1 in base style, part 2 in red+underline, part 3 in green+background.
        let parts: [(text: String, color: VColorDescriptor, underline: Int, background: VColorDescriptor?)] = [
            ("Red underlined ", VColorDescriptor(red: 1, green: 0, blue: 0, alpha: 1), NSUnderlineStyle.single.rawValue, nil),
            ("green with background. ", VColorDescriptor(red: 0, green: 0.5, blue: 0, alpha: 1), 0, VColorDescriptor(red: 1, green: 1, blue: 0, alpha: 0.3)),
            ("Back to normal text ", baseColor, 0, nil),
            ("More styled content that wraps nicely ", VColorDescriptor(red: 0, green: 0, blue: 1, alpha: 1), NSUnderlineStyle.single.rawValue, nil),
            ("and finishes with base style text. ", baseColor, 0, nil)
        ]

        for partIdx in 0..<parts.count {
            accumulated += parts[partIdx].text

            // Build runs to cover the full accumulated content.
            var runs: [TextRun] = []
            var cursor = 0
            for j in 0...partIdx {
                let partLength = (parts[j].text as NSString).length
                let run = TextRun(
                    length: partLength,
                    font: baseFont,
                    color: parts[j].color,
                    underlineStyle: parts[j].underline,
                    backgroundColor: parts[j].background
                )
                runs.append(run)
                cursor += partLength
            }

            let descriptor = makeDescriptor(content: accumulated, fontSize: fontSize, runs: runs)
            let (height, _) = rasterizer.append(descriptor, width: width, scale: scale)
            if rasterizer._debugLastAppendWasIncremental { incrementalCount += 1 }

            let freshDescriptor = makeDescriptor(content: accumulated, fontSize: fontSize, runs: runs)
            guard let freshImage = rasterizeText(freshDescriptor, size: CGSize(width: width, height: height), scale: scale) else {
                XCTFail("part \(partIdx): fresh rasterizeText failed")
                continue
            }

            guard let composite = rasterizer.finish()?.image else {
                XCTFail("part \(partIdx): rasterizer.finish() returned nil")
                continue
            }

            XCTAssertEqual(composite.width, freshImage.width, "part \(partIdx): width mismatch")
            XCTAssertEqual(composite.height, freshImage.height, "part \(partIdx): height mismatch")
            XCTAssertEqual(
                pixelBytes(of: composite), pixelBytes(of: freshImage),
                "part \(partIdx): styled runs pixel mismatch"
            )
        }
        XCTAssertGreaterThan(incrementalCount, 0, "same-font styled runs must take the incremental path")
    }

    // MARK: - AC3d: testInlineMathAndMonospaceRuns_ResetPathMatchesFreshRender

    /// Tests that inline math and monospace-font runs force the reset path (not incremental).
    /// Verifies pixel-perfect match to fresh rasterizeText despite reset path.
    func testInlineMathAndMonospaceRuns_ResetPathMatchesFreshRender() {
        let width: CGFloat = 300
        let scale: CGFloat = 2
        let fontSize: CGFloat = 15
        let baseFont = VFontDescriptor(size: fontSize, weight: 0)
        let baseColor = VColorDescriptor(red: 0, green: 0, blue: 0, alpha: 1)
        let monoFont = VFontDescriptor(size: fontSize, weight: 0, family: "Courier New")

        let rasterizer = HotBlockRasterizer()

        // Test monospace-font run (forces reset path).
        let content1 = "Text with inline code variable here more text."
        var runs: [TextRun] = [
            TextRun(length: 19, font: baseFont, color: baseColor),  // "Text with inline "
            TextRun(length: 12, font: monoFont, color: baseColor),  // "code variable"
            TextRun(length: 17, font: baseFont, color: baseColor)   // " here more text."
        ]

        let descriptor1 = makeDescriptor(content: content1, fontSize: fontSize, runs: runs)
        let (height1, _) = rasterizer.append(descriptor1, width: width, scale: scale)
        XCTAssertFalse(rasterizer._debugLastAppendWasIncremental,
            "first append with monospace run must take reset path")

        let fresh1 = makeDescriptor(content: content1, fontSize: fontSize, runs: runs)
        guard let freshImage1 = rasterizeText(fresh1, size: CGSize(width: width, height: height1), scale: scale) else {
            XCTFail("fresh rasterizeText (monospace) failed")
            return
        }
        guard let composite1 = rasterizer.finish()?.image else {
            XCTFail("first append: rasterizer.finish() returned nil")
            return
        }

        XCTAssertEqual(pixelBytes(of: composite1), pixelBytes(of: freshImage1),
            "monospace-font run reset path must match fresh render")

        // Second append with monospace run should also take reset path.
        let content2 = "Text with inline code variable here more text. Extended with more monospace_code here."
        runs = [
            TextRun(length: 19, font: baseFont, color: baseColor),
            TextRun(length: 12, font: monoFont, color: baseColor),
            TextRun(length: 46, font: baseFont, color: baseColor),
            TextRun(length: 17, font: monoFont, color: baseColor),
            TextRun(length: 5, font: baseFont, color: baseColor)
        ]

        let descriptor2 = makeDescriptor(content: content2, fontSize: fontSize, runs: runs)
        let (height2, _) = rasterizer.append(descriptor2, width: width, scale: scale)
        XCTAssertFalse(rasterizer._debugLastAppendWasIncremental,
            "second append with different monospace run must take reset path")

        let fresh2 = makeDescriptor(content: content2, fontSize: fontSize, runs: runs)
        guard let freshImage2 = rasterizeText(fresh2, size: CGSize(width: width, height: height2), scale: scale) else {
            XCTFail("fresh rasterizeText (extended monospace) failed")
            return
        }
        guard let composite2 = rasterizer.finish()?.image else {
            XCTFail("second append: rasterizer.finish() returned nil")
            return
        }

        XCTAssertEqual(composite2.width, freshImage2.width, "extended monospace: width mismatch")
        XCTAssertEqual(composite2.height, freshImage2.height, "extended monospace: height mismatch")
        XCTAssertEqual(pixelBytes(of: composite2), pixelBytes(of: freshImage2),
            "extended monospace run reset path must match fresh render")
    }

    // MARK: - blockquote bar: testLeadingBar_MatchesFreshRender

    /// Streams text with a blockquote leading bar across tile boundaries at scale 2.
    /// Verifies pixel-perfect match to fresh rasterizeText after each append.
    func testLeadingBar_MatchesFreshRender() {
        let width: CGFloat = 300
        let scale: CGFloat = 2
        let fontSize: CGFloat = 15
        let barColor = VColorDescriptor(red: 0.8, green: 0.8, blue: 0.8, alpha: 1)
        let barWidth: CGFloat = 4
        let barGap: CGFloat = 8

        let rasterizer = HotBlockRasterizer(maxTileByteCost: smallBudget(width: width, scale: scale, rows: 20))
        var accumulated = ""
        var incrementalCount = 0

        let parts = [
            "This is a blockquote with a leading bar. ",
            "It continues across multiple lines. ",
            "Each append should match a fresh render exactly. ",
            "The bar sits to the left and affects layout via headIndent. "
        ]

        for (partIdx, part) in parts.enumerated() {
            accumulated += part

            let descriptor = makeDescriptor(
                content: accumulated,
                fontSize: fontSize,
                leadingBarColor: barColor,
                leadingBarWidth: barWidth,
                leadingBarGap: barGap
            )
            let (height, _) = rasterizer.append(descriptor, width: width, scale: scale)
            if rasterizer._debugLastAppendWasIncremental { incrementalCount += 1 }

            let freshDescriptor = makeDescriptor(
                content: accumulated,
                fontSize: fontSize,
                leadingBarColor: barColor,
                leadingBarWidth: barWidth,
                leadingBarGap: barGap
            )
            guard let freshImage = rasterizeText(freshDescriptor, size: CGSize(width: width, height: height), scale: scale) else {
                XCTFail("part \(partIdx): fresh rasterizeText failed")
                continue
            }

            guard let composite = rasterizer.finish()?.image else {
                XCTFail("part \(partIdx): rasterizer.finish() returned nil")
                continue
            }

            XCTAssertEqual(composite.width, freshImage.width, "part \(partIdx): width mismatch")
            XCTAssertEqual(composite.height, freshImage.height, "part \(partIdx): height mismatch")
            XCTAssertEqual(
                pixelBytes(of: composite), pixelBytes(of: freshImage),
                "part \(partIdx): leading bar pixel mismatch"
            )
        }
        XCTAssertGreaterThan(incrementalCount, 0, "an unchanged leading bar must not force a reset")
    }
}
#endif
