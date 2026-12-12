// TextLinkHitTest.swift

#if canImport(UIKit)
import UIKit

/// A link under a touch: its URL and the line segment that was touched, in text-local coordinates.
struct TextLinkHit {
    let url: URL
    let rect: CGRect
}

/// True if any run carries a link, so a tap on plain text never pays for a TextKit layout.
nonisolated func textHasLinks(_ descriptor: TextDescriptor) -> Bool {
    descriptor.runs.contains { $0.linkURL != nil }
}

/// The link under `localPoint` (relative to the text draw origin), or nil.
/// Lays the text out again with the rasterizer's builder at the same wrap width, so the rects
/// match the drawn glyphs. `slop` widens each segment to forgive an imprecise finger.
nonisolated func textLinkHit(
    in descriptor: TextDescriptor, wrapWidth: CGFloat, at localPoint: CGPoint, slop: CGFloat = 4
) -> TextLinkHit? {
    guard textHasLinks(descriptor), wrapWidth > 0 else { return nil }
    for (url, rects) in textLinkRects(in: descriptor, wrapWidth: wrapWidth) {
        if let rect = rects.first(where: { $0.insetBy(dx: -slop, dy: -slop).contains(localPoint) }) {
            return TextLinkHit(url: url, rect: rect)
        }
    }
    return nil
}

/// Every link with its segment rects in text-local coordinates, one rect per line it spans.
nonisolated func textLinkRects(in descriptor: TextDescriptor, wrapWidth: CGFloat) -> [(URL, [CGRect])] {
    let layout = makeTextKitLayout(descriptor, layoutWidth: wrapWidth)
    let storage = layout.storage
    let manager = layout.manager
    guard let text = storage.attributedString else { return [] }
    manager.ensureLayout(for: manager.documentRange)
    var links: [(URL, NSRange)] = []
    text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, range, _ in
        if let url = value as? URL { links.append((url, range)) }
    }
    let doc = storage.documentRange.location
    return links.compactMap { url, range in
        guard let lo = storage.location(doc, offsetBy: range.location),
              let hi = storage.location(doc, offsetBy: NSMaxRange(range)),
              let textRange = NSTextRange(location: lo, end: hi) else { return nil }
        var rects: [CGRect] = []
        manager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
            if frame.width > 0 { rects.append(frame) }
            return true
        }
        return rects.isEmpty ? nil : (url, rects)
    }
}
#endif
