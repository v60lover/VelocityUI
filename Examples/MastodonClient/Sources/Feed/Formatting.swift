// Formatting.swift

import Foundation
import VelocityUI

enum RelativeTime {
    /// Threads-style age: "now", "45s", "12m", "3h", "5d", "2w", then a short date.
    static func short(from date: Date, to now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        switch seconds {
        case ..<5: return "now"
        case ..<60: return "\(seconds)s"
        case ..<3600: return "\(seconds / 60)m"
        case ..<86_400: return "\(seconds / 3600)h"
        case ..<604_800: return "\(seconds / 86_400)d"
        case ..<(4 * 604_800): return "\(seconds / 604_800)w"
        default: return date.formatted(.dateTime.day().month(.twoDigits).year(.twoDigits))
        }
    }
}

enum CountFormat {
    /// 999 -> "999", 1_234 -> "1.2K", 15_300 -> "15K", 2_400_000 -> "2.4M".
    static func short(_ value: Int) -> String {
        func scaled(_ divisor: Double, _ suffix: String) -> String {
            let v = Double(value) / divisor
            return v < 10 ? String(format: "%.1f%@", v, suffix).replacingOccurrences(of: ".0", with: "")
                : "\(Int(v))\(suffix)"
        }
        switch value {
        case ..<1000: return "\(value)"
        case ..<1_000_000: return scaled(1000, "K")
        default: return scaled(1_000_000, "M")
        }
    }
}

enum RichTextRuns {
    /// Runs covering all of `rich.text`: plain stretches in `color`, spans in `linkColor`.
    /// Mentions and hashtags carry an action (in-app), links carry their URL (opened outside).
    static func make(_ rich: RichText, font: VFontDescriptor, color: VColorDescriptor, linkColor: VColorDescriptor) -> [TextRun] {
        let total = rich.text.utf16.count
        var runs: [TextRun] = []
        var cursor = 0
        for span in rich.spans.sorted(by: { $0.range.location < $1.range.location }) {
            guard span.range.location >= cursor, span.range.upperBound <= total else { continue }
            if span.range.location > cursor {
                runs.append(TextRun(length: span.range.location - cursor, font: font, color: color))
            }
            switch span.kind {
            case .link(let url):
                runs.append(TextRun(length: span.range.length, font: font, color: linkColor, linkURL: url))
            case .mention(let url):
                runs.append(TextRun(length: span.range.length, font: font, color: linkColor,
                                    action: ActionID(PostAction.mention(url))))
            case .hashtag(let tag):
                runs.append(TextRun(length: span.range.length, font: font, color: linkColor,
                                    action: ActionID(PostAction.hashtag(tag))))
            }
            cursor = span.range.upperBound
        }
        if cursor < total {
            runs.append(TextRun(length: total - cursor, font: font, color: color))
        }
        return runs
    }
}
