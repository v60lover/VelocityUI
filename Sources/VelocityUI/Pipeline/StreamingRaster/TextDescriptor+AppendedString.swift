// TextDescriptor+AppendedString.swift

#if canImport(UIKit)
import UIKit

extension TextDescriptor {
    /// `attributedString`'s tail from UTF-16 offset `start`, built only from the spans that reach
    /// it (same clamping and base-style remainder). Callers must rule out `mathSource` runs.
    func appendedAttributedString(fromUTF16Offset start: Int) -> NSAttributedString {
        let ns = content as NSString
        guard start < ns.length else { return NSAttributedString() }
        guard !runs.isEmpty else {
            return NSAttributedString(string: ns.substring(from: start), attributes: makeAttributes())
        }
        let result = NSMutableAttributedString()
        var cursor = 0
        for run in runs {
            let length = min(run.length, ns.length - cursor)
            guard length > 0 else { continue }
            let lower = max(cursor, start)
            if lower < cursor + length {
                let span = ns.substring(with: NSRange(location: lower, length: cursor + length - lower))
                result.append(NSAttributedString(string: span, attributes: run.makeAttributes(base: self)))
            }
            cursor += length
        }
        if cursor < ns.length {
            result.append(NSAttributedString(string: ns.substring(from: max(cursor, start)), attributes: makeAttributes()))
        }
        return result
    }
}
#endif
