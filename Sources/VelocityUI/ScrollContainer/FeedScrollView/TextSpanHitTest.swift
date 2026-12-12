// TextSpanHitTest.swift

#if canImport(UIKit)
import UIKit

/// What a tappable text span leads to.
enum TextSpanTarget: Equatable {
    case link(URL)
    case action(ActionID)
}

/// A tappable span under a touch: its target and the line segment that was touched, in
/// text-local coordinates.
struct TextSpanHit {
    let target: TextSpanTarget
    let rect: CGRect
}

/// Tappable spans in document order, with UTF-16 ranges clamped the same way
/// `TextDescriptor.attributedString` clamps runs. A run with both an action and a link is an
/// action. Links count only when `includeLinks` is true.
nonisolated func textSpans(_ descriptor: TextDescriptor, includeLinks: Bool) -> [(TextSpanTarget, NSRange)] {
    let total = (descriptor.content as NSString).length
    var spans: [(TextSpanTarget, NSRange)] = []
    var cursor = 0
    for run in descriptor.runs {
        let length = min(run.length, total - cursor)
        guard length > 0 else { continue }
        let range = NSRange(location: cursor, length: length)
        if let action = run.action {
            spans.append((.action(action), range))
        } else if includeLinks, let url = run.linkURL {
            spans.append((.link(url), range))
        }
        cursor += length
    }
    return spans
}

/// Every tappable span with its segment rects in text-local coordinates, one rect per line it spans.
/// Lays the text out again with the rasterizer's builder at the same wrap width, so the rects
/// match the drawn glyphs.
nonisolated func textSpanRects(
    in descriptor: TextDescriptor, wrapWidth: CGFloat, includeLinks: Bool
) -> [(TextSpanTarget, [CGRect])] {
    let descriptor = descriptor.applyingReadMore(wrapWidth: wrapWidth)
    let spans = textSpans(descriptor, includeLinks: includeLinks)
    guard !spans.isEmpty, wrapWidth > 0 else { return [] }
    let layout = makeTextKitLayout(descriptor, layoutWidth: wrapWidth)
    let storage = layout.storage
    let manager = layout.manager
    manager.ensureLayout(for: manager.documentRange)
    let doc = storage.documentRange.location
    return spans.compactMap { target, range in
        guard let lo = storage.location(doc, offsetBy: range.location),
              let hi = storage.location(doc, offsetBy: NSMaxRange(range)),
              let textRange = NSTextRange(location: lo, end: hi) else { return nil }
        var rects: [CGRect] = []
        manager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
            if frame.width > 0 { rects.append(frame) }
            return true
        }
        return rects.isEmpty ? nil : (target, rects)
    }
}

/// The tappable span under `localPoint` (relative to the text draw origin), or nil. Text without
/// tappable runs returns before any layout. `slop` widens each segment to forgive a finger.
nonisolated func textSpanHit(
    in descriptor: TextDescriptor, wrapWidth: CGFloat, at localPoint: CGPoint,
    includeLinks: Bool, slop: CGFloat = 4
) -> TextSpanHit? {
    for (target, rects) in textSpanRects(in: descriptor, wrapWidth: wrapWidth, includeLinks: includeLinks) {
        if let rect = rects.first(where: { $0.insetBy(dx: -slop, dy: -slop).contains(localPoint) }) {
            return TextSpanHit(target: target, rect: rect)
        }
    }
    return nil
}
#endif
