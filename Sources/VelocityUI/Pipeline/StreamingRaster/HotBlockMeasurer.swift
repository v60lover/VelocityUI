// HotBlockMeasurer.swift

#if canImport(UIKit)
import UIKit
import SwaTex
import SwaTexRender

/// Measures one still-growing hot text block. On a pure append, re-measures only the
/// new suffix (O(appended)) instead of the whole block; anything else falls back to a
/// full re-measure. One instance per hot block — discard on freeze or cell recycle.
final class HotBlockMeasurer {
    /// Every `TextDescriptor` field that affects geometry except `content`. Can't use
    /// `descriptor.layoutHash` for this — it folds `content` in, so an appended suffix
    /// always changes it. This isolates "did anything besides the content change."
    private struct AttributeFingerprint: Equatable {
        let font: VFontDescriptor
        let color: VColorDescriptor
        let lineLimit: Int?
        let lineBreakMode: Int
        let underlineStyle: Int
        let strikethroughStyle: Int
        let kerning: CGFloat
        let lineSpacing: CGFloat
        let contentSizeCategory: VContentSizeCategory

        init(_ descriptor: TextDescriptor) {
            font = descriptor.font
            color = descriptor.color
            lineLimit = descriptor.lineLimit
            lineBreakMode = descriptor.lineBreakMode
            underlineStyle = descriptor.underlineStyle
            strikethroughStyle = descriptor.strikethroughStyle
            kerning = descriptor.kerning
            lineSpacing = descriptor.lineSpacing
            contentSizeCategory = descriptor.contentSizeCategory
        }
    }

    /// `internal`, not `private`: `_debugFragmentRanges()` in HotBlockMeasurer+TestHooks.swift
    /// reads this. Read-only in practice — every edit still goes through `measure(_:width:)`.
    let contentStorage = NSTextContentStorage()
    /// `internal`, not `private`: `HotBlockRasterizer` reads this to enumerate fragments
    /// for its tail-strip composite, reusing this layout manager instead of standing up
    /// a duplicate. Read-only in practice — every edit still goes through `measure(_:width:)`.
    let layoutManager = NSTextLayoutManager()
    private let container: NSTextContainer
    /// Legacy `NSTextStorage` bridge every edit goes through. Never reassigned —
    /// reassigning it tears the bridge to nil for the instance's life.
    private let storage: NSTextStorage

    private var lastContent: String = ""
    private var lastWidth: CGFloat = -1
    private var lastAttributes: AttributeFingerprint?
    private var lastRuns: [TextRun] = []

    init() {
        container = NSTextContainer(size: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        // Match TextMeasurementContext and rasterizeText: zero the legacy 5pt-per-side inset so
        // the hot (streaming) measure agrees with the sealed measure and the rendered bitmap.
        container.lineFragmentPadding = 0
        container.lineBreakMode = .byWordWrapping
        layoutManager.textContainer = container
        contentStorage.addTextLayoutManager(layoutManager)
        guard let storage = contentStorage.textStorage else {
            fatalError("contentStorage.textStorage is nil immediately after addTextLayoutManager — TextKit2's legacy bridge contract changed")
        }
        self.storage = storage
    }

    /// True if `descriptor` carries any run the flat append-delta path can't handle: an
    /// attachment-bearing math run (can't be spliced across a chunk boundary — a formula may
    /// arrive as `'$x^'` then `'2$'`), or a run whose font diverges from the base font (e.g. an
    /// inline-`code` monospace span, which needs the run-aware attributed string to measure at
    /// its own height).
    private func hasAttachmentOrDivergentStyleRun(_ descriptor: TextDescriptor) -> Bool {
        descriptor.runs.contains { $0.mathSource != nil || $0.font != descriptor.font }
    }

    /// True if the next `measure(_:width:)` call for these arguments would take the
    /// incremental append path.
    func isAppendOnly(_ descriptor: TextDescriptor, width: CGFloat) -> Bool {
        guard let lastAttributes,
              lastAttributes == AttributeFingerprint(descriptor),
              width == lastWidth,
              !hasAttachmentOrDivergentStyleRun(descriptor),
              runsExtend(lastRuns, to: descriptor.runs, previousLength: (lastContent as NSString).length)
        else { return false }
        return descriptor.content.hasPrefix(lastContent)
    }

    /// True if `new` styles the already-stored prefix exactly like `old` did: every old run kept,
    /// only the last one allowed to grow. The storage keeps the prefix's attributes, and
    /// `HotBlockRasterizer` draws from it, so a restyled prefix must take the full path.
    private func runsExtend(_ old: [TextRun], to new: [TextRun], previousLength: Int) -> Bool {
        guard old.isEmpty == new.isEmpty else { return false }
        guard let oldLast = old.last else { return true }
        guard new.count >= old.count, new[..<(old.count - 1)].elementsEqual(old[..<(old.count - 1)]) else { return false }
        let grown = new[old.count - 1]
        guard Self.sameStyle(grown, oldLast), grown.length >= oldLast.length else { return false }
        // Old runs under-covered the old content: that remainder was stored in base style.
        let coverage = old.reduce(0) { $0 + $1.length }
        return coverage >= previousLength || (new.count == old.count && grown.length == oldLast.length)
    }

    private static func sameStyle(_ a: TextRun, _ b: TextRun) -> Bool {
        a.font == b.font && a.color == b.color && a.underlineStyle == b.underlineStyle
            && a.strikethroughStyle == b.strikethroughStyle && a.backgroundColor == b.backgroundColor
            && a.linkURL == b.linkURL && a.mathSource == b.mathSource
    }

    /// Measures `descriptor` at `width`, taking the O(appended) path when
    /// `isAppendOnly(_:width:)` is true. Returns height only, not tight width — a tight
    /// width needs walking every fragment; use `TextMeasurementContext` for that.
    ///
    /// `formulaCache`/`fontProvider` thread the same instances the sealed path uses
    /// (`RenderEnvironment.formulaCache`/`.mathFontProvider`) into the non-append branch's
    /// run-aware attributed string, so a hot inline formula typesets identically to its sealed
    /// render — no jump when the block freezes. `scale` is fixed at 1: attachments are never
    /// drawn during pure measurement, only sized.
    @discardableResult
    func measure(
        _ descriptor: TextDescriptor, width: CGFloat,
        formulaCache: FormulaCache? = nil, fontProvider: KaTeXFontProvider? = nil
    ) -> (height: CGFloat, appended: Bool) {
        let appended = isAppendOnly(descriptor, width: width)

        if appended {
            // Append into existing storage so TextKit2 invalidates only the edited range.
            // Never touch container geometry here — even a same-value assignment risks
            // TextKit2 treating it as a change and invalidating everything, silently
            // reintroducing the O(block) cost this type exists to avoid.
            //
            // Run-aware (color/underline/background/link), so the storage `HotBlockRasterizer`
            // draws from matches a fresh render. `isAppendOnly` ruled out math/divergent-font runs.
            let attributedDelta = descriptor.appendedAttributedString(
                fromUTF16Offset: (lastContent as NSString).length
            )
            contentStorage.performEditingTransaction {
                storage.replaceCharacters(in: NSRange(location: storage.length, length: 0), with: attributedDelta)
            }
        } else {
            // Non-append fallback: replace the whole range. Correct here because the
            // block genuinely changed everywhere (or this is the first call, or the
            // descriptor carries a math/styled run isAppendOnly rejected above).
            container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
            container.maximumNumberOfLines = descriptor.lineLimit ?? 0
            container.lineBreakMode = NSLineBreakMode(rawValue: descriptor.lineBreakMode) ?? .byWordWrapping
            let full = descriptor.attributedString(formulaCache: formulaCache, fontProvider: fontProvider, scale: 1)
            contentStorage.performEditingTransaction {
                storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: full)
            }
        }

        layoutManager.ensureLayout(for: layoutManager.documentRange)
        let height = layoutManager.usageBoundsForTextContainer.height

        lastContent = descriptor.content
        lastWidth = width
        lastAttributes = AttributeFingerprint(descriptor)
        lastRuns = descriptor.runs

        return (height, appended)
    }
}
#endif
