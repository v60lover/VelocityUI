// TextDescriptor+ReadMore.swift

#if canImport(UIKit)
import UIKit

extension TextDescriptor {
    /// The text as drawn at `wrapWidth`: cut at the end of line `lineLimit` and ended with
    /// "… " + the read-more token when the full text needs more lines, otherwise unchanged.
    /// Measure, raster, tap and selection all lay out through this, so they agree on the cut.
    /// The result carries no token, so applying it again is a no-op.
    nonisolated func applyingReadMore(wrapWidth: CGFloat) -> TextDescriptor {
        guard let token = readMore else { return self }
        let plain = replacing(content: content, runs: runs, lineLimit: lineLimit)
        guard let limit = lineLimit, limit > 0, wrapWidth > 0 else { return plain }
        let unlimited = replacing(content: content, runs: runs, lineLimit: nil)
        let lines = lineEnds(unlimited, wrapWidth: wrapWidth)
        guard lines.count > limit else { return plain }

        let text = content as NSString
        var cut = trimmedEnd(text, before: lines[limit - 1])
        var candidate = withToken(token, cutAt: cut)
        // The token can push the last line over; drop a word at a time until it fits.
        var attempts = 0
        while attempts < 32, cut > 0, lineEnds(candidate.unlimited, wrapWidth: wrapWidth).count > limit {
            cut = trimmedEnd(text, before: previousWordStart(text, before: cut))
            candidate = withToken(token, cutAt: cut)
            attempts += 1
        }
        return candidate.limited
    }

    private func withToken(_ token: ReadMoreToken, cutAt cut: Int) -> (limited: TextDescriptor, unlimited: TextDescriptor) {
        let ellipsis = "\u{2026} "
        let prefix = (content as NSString).substring(to: cut)
        var newRuns = clippedRuns(to: cut)
        newRuns.append(TextRun(
            length: (ellipsis as NSString).length, font: font, color: color,
            underlineStyle: underlineStyle, strikethroughStyle: strikethroughStyle
        ))
        newRuns.append(TextRun(
            length: (token.text as NSString).length, font: font, color: token.color, action: token.action
        ))
        let newContent = prefix + ellipsis + token.text
        return (replacing(content: newContent, runs: newRuns, lineLimit: lineLimit),
                replacing(content: newContent, runs: newRuns, lineLimit: nil))
    }

    /// The runs covering the first `cut` UTF-16 units; plain text becomes one base-style run.
    private func clippedRuns(to cut: Int) -> [TextRun] {
        guard !runs.isEmpty else {
            return cut > 0 ? [TextRun(length: cut, font: font, color: color,
                                      underlineStyle: underlineStyle, strikethroughStyle: strikethroughStyle)] : []
        }
        var result: [TextRun] = []
        var cursor = 0
        for run in runs where cursor < cut {
            let length = min(run.length, cut - cursor)
            guard length > 0 else { continue }
            result.append(TextRun(
                length: length, font: run.font, color: run.color, underlineStyle: run.underlineStyle,
                strikethroughStyle: run.strikethroughStyle, backgroundColor: run.backgroundColor,
                linkURL: run.linkURL, action: run.action
            ))
            cursor += length
        }
        if cursor < cut {
            result.append(TextRun(length: cut - cursor, font: font, color: color,
                                  underlineStyle: underlineStyle, strikethroughStyle: strikethroughStyle))
        }
        return result
    }

    private func replacing(content: String, runs: [TextRun], lineLimit: Int?) -> TextDescriptor {
        TextDescriptor(
            content: content, font: font, color: color, lineLimit: lineLimit, lineBreakMode: lineBreakMode,
            underlineStyle: underlineStyle, strikethroughStyle: strikethroughStyle,
            kerning: kerning, lineSpacing: lineSpacing, contentSizeCategory: contentSizeCategory, runs: runs,
            leadingBarColor: leadingBarColor, leadingBarWidth: leadingBarWidth, leadingBarGap: leadingBarGap,
            ruleColor: ruleColor, alignment: alignment, maxWidthFraction: maxWidthFraction,
            layoutHash: layoutHash, appearanceHash: appearanceHash,
            backgroundChrome: backgroundChrome, readMore: nil
        )
    }
}

/// UTF-16 end offset of every laid-out line, in order.
private nonisolated func lineEnds(_ descriptor: TextDescriptor, wrapWidth: CGFloat) -> [Int] {
    let layout = makeTextKitLayout(descriptor, layoutWidth: wrapWidth)
    let storage = layout.storage
    let manager = layout.manager
    let doc = storage.documentRange.location
    var ends: [Int] = []
    manager.enumerateTextLayoutFragments(from: doc, options: [.ensuresLayout]) { fragment in
        let start = storage.offset(from: doc, to: fragment.rangeInElement.location)
        for line in fragment.textLineFragments {
            ends.append(start + NSMaxRange(line.characterRange))
        }
        return true
    }
    return ends
}

/// `end` moved back past trailing whitespace and newlines.
private nonisolated func trimmedEnd(_ text: NSString, before end: Int) -> Int {
    var i = min(end, text.length)
    while i > 0, let scalar = UnicodeScalar(text.character(at: i - 1)),
          CharacterSet.whitespacesAndNewlines.contains(scalar) { i -= 1 }
    return i
}

/// Start of the word that ends at `end`, or `end - 1` inside one long word.
private nonisolated func previousWordStart(_ text: NSString, before end: Int) -> Int {
    let space = text.rangeOfCharacter(
        from: .whitespacesAndNewlines, options: .backwards, range: NSRange(location: 0, length: end)
    )
    return space.location == NSNotFound ? max(0, end - 1) : space.location
}
#endif
