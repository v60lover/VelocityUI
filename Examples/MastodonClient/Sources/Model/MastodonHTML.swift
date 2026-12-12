// MastodonHTML.swift

import Foundation

/// Plain text plus tappable spans, parsed from a Mastodon status `content` HTML string.
struct RichText: Sendable, Equatable {
    enum Kind: Sendable, Hashable {
        case link(URL)
        case mention(URL)
        case hashtag(String)
    }

    struct Span: Sendable, Equatable {
        /// UTF-16 range in `text`.
        let range: NSRange
        let kind: Kind
    }

    var text: String
    var spans: [Span]
}

/// Converts the small HTML subset Mastodon emits (`<p>`, `<br>`, `<a>`, `<span>`) into
/// `RichText`. Follows Mastodon's own display rules: `span.invisible` is dropped and
/// `span.ellipsis` gets a trailing "…", so long URLs show as `example.com/long-pa…`.
enum MastodonHTML {
    static func parse(_ html: String) -> RichText {
        var parser = Parser()
        parser.run(html)
        // Trim surrounding whitespace, shifting span ranges by what was cut from the front.
        let text = parser.output
        let leading = text.prefix { $0.isWhitespace }.utf16.count
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let length = trimmed.utf16.count
        let spans = parser.spans.compactMap { span -> RichText.Span? in
            let start = span.range.location - leading
            let end = min(start + span.range.length, length)
            guard start >= 0, end > start else { return nil }
            return RichText.Span(range: NSRange(location: start, length: end - start), kind: span.kind)
        }
        return RichText(text: trimmed, spans: spans)
    }

    private struct Parser {
        var output = ""
        var outputLength = 0  // UTF-16 length of `output`
        var spans: [RichText.Span] = []
        /// One entry per open `<span>`: true when it is `invisible`, so its text is dropped.
        var spanStack: [(invisible: Bool, ellipsis: Bool)] = []
        var openLink: (start: Int, href: String, classes: String)?
        var paragraphCount = 0

        mutating func run(_ html: String) {
            var index = html.startIndex
            while index < html.endIndex {
                if html[index] == "<", let close = html[index...].firstIndex(of: ">") {
                    handleTag(String(html[html.index(after: index)..<close]))
                    index = html.index(after: close)
                } else {
                    let next = html[index...].firstIndex(of: "<") ?? html.endIndex
                    appendText(decodeEntities(String(html[index..<next])))
                    index = next
                }
            }
        }

        private var hidden: Bool { spanStack.contains { $0.invisible } }

        private mutating func append(_ string: String) {
            output += string
            outputLength += string.utf16.count
        }

        private mutating func appendText(_ string: String) {
            guard !hidden else { return }
            append(string)
        }

        private mutating func handleTag(_ raw: String) {
            let isClosing = raw.hasPrefix("/")
            let body = isClosing ? String(raw.dropFirst()) : raw
            let name = body.prefix { !$0.isWhitespace && $0 != "/" }.lowercased()
            switch (name, isClosing) {
            case ("p", false):
                if paragraphCount > 0 { append("\n\n") }
                paragraphCount += 1
            case ("br", _):
                append("\n")
            case ("span", false):
                let classes = attribute("class", in: body) ?? ""
                spanStack.append((classes.contains("invisible"), classes.contains("ellipsis")))
            case ("span", true):
                if let top = spanStack.popLast(), top.ellipsis, !hidden { append("…") }
            case ("a", false):
                openLink = (outputLength, attribute("href", in: body) ?? "", attribute("class", in: body) ?? "")
            case ("a", true):
                closeLink()
            default:
                break
            }
        }

        private mutating func closeLink() {
            guard let link = openLink else { return }
            openLink = nil
            let range = NSRange(location: link.start, length: outputLength - link.start)
            guard range.length > 0 else { return }
            let label = (output as NSString).substring(with: range)
            let kind: RichText.Kind?
            if link.classes.contains("hashtag") || label.hasPrefix("#") {
                kind = .hashtag(String(label.drop { $0 == "#" }))
            } else if link.classes.contains("mention"), let url = URL(string: link.href) {
                kind = .mention(url)
            } else if let url = URL(string: link.href) {
                kind = .link(url)
            } else {
                kind = nil
            }
            if let kind { spans.append(.init(range: range, kind: kind)) }
        }

        private func attribute(_ name: String, in tag: String) -> String? {
            guard let start = tag.range(of: "\(name)=\"") else { return nil }
            let rest = tag[start.upperBound...]
            guard let end = rest.firstIndex(of: "\"") else { return nil }
            return decodeEntities(String(rest[..<end]))
        }
    }

    static func decodeEntities(_ string: String) -> String {
        guard string.contains("&") else { return string }
        var result = ""
        var index = string.startIndex
        while index < string.endIndex {
            if string[index] == "&", let semi = string[index...].prefix(10).firstIndex(of: ";") {
                let entity = string[string.index(after: index)..<semi]
                if let decoded = decode(entity) {
                    result += decoded
                    index = string.index(after: semi)
                    continue
                }
            }
            result.append(string[index])
            index = string.index(after: index)
        }
        return result
    }

    private static func decode(_ entity: Substring) -> String? {
        switch entity {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "nbsp": return "\u{00A0}"
        default:
            guard entity.hasPrefix("#") else { return nil }
            let digits = entity.dropFirst()
            let value = digits.hasPrefix("x") || digits.hasPrefix("X")
                ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
            return value.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
        }
    }
}
