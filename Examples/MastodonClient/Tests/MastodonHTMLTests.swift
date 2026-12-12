// MastodonHTMLTests.swift

import XCTest
@testable import MastodonClient

final class MastodonHTMLTests: XCTestCase {
    func testParagraphsAndBreaks() {
        let rich = MastodonHTML.parse("<p>Hello<br>world</p><p>Second &amp; last</p>")
        XCTAssertEqual(rich.text, "Hello\nworld\n\nSecond & last")
        XCTAssertTrue(rich.spans.isEmpty)
    }

    func testMentionHashtagAndLinkSpans() {
        let html = """
        <p><span class="h-card"><a href="https://mastodon.social/@anna" class="u-url mention">@<span>anna</span></a></span> \
        look <a href="https://mastodon.social/tags/Swift" class="mention hashtag" rel="tag">#<span>Swift</span></a> \
        <a href="https://example.com/a/very/long/path" rel="nofollow noopener" target="_blank">\
        <span class="invisible">https://</span><span class="ellipsis">example.com/a/very</span>\
        <span class="invisible">/long/path</span></a></p>
        """
        let rich = MastodonHTML.parse(html)
        XCTAssertEqual(rich.text, "@anna look #Swift example.com/a/very…")
        let ns = rich.text as NSString
        XCTAssertEqual(rich.spans.map { ns.substring(with: $0.range) }, ["@anna", "#Swift", "example.com/a/very…"])
        XCTAssertEqual(rich.spans[0].kind, .mention(URL(string: "https://mastodon.social/@anna")!))
        XCTAssertEqual(rich.spans[1].kind, .hashtag("Swift"))
        XCTAssertEqual(rich.spans[2].kind, .link(URL(string: "https://example.com/a/very/long/path")!))
    }

    func testNumericEntitiesAndEmojiRanges() {
        let rich = MastodonHTML.parse("<p>caf&#233; 🐈 <a href=\"https://x.org\">x.org</a></p>")
        XCTAssertEqual(rich.text, "café 🐈 x.org")
        XCTAssertEqual((rich.text as NSString).substring(with: rich.spans[0].range), "x.org")
    }

    func testRunsCoverWholeText() {
        let rich = MastodonHTML.parse("<p>a <a href=\"https://x.org\">link</a> b</p>")
        let runs = RichTextRuns.make(rich, font: Style.body, color: Style.text, linkColor: Style.link)
        XCTAssertEqual(runs.map(\.length).reduce(0, +), rich.text.utf16.count)
        XCTAssertEqual(runs.map(\.length), [2, 4, 2])
        XCTAssertEqual(runs[1].linkURL, URL(string: "https://x.org"))
    }

    func testCountAndTimeFormats() {
        XCTAssertEqual(CountFormat.short(999), "999")
        XCTAssertEqual(CountFormat.short(1_000), "1K")
        XCTAssertEqual(CountFormat.short(1_234), "1.2K")
        XCTAssertEqual(CountFormat.short(15_300), "15K")
        let now = Date()
        XCTAssertEqual(RelativeTime.short(from: now.addingTimeInterval(-3 * 3600), to: now), "3h")
        XCTAssertEqual(RelativeTime.short(from: now.addingTimeInterval(-90), to: now), "1m")
    }

    func testTagSearchDecodesWeeklyUses() throws {
        let json = #"{"name":"Caturday","url":"x","history":[{"day":"1","uses":"242","accounts":"9"},{"day":"0","uses":"8","accounts":"1"}]}"#
        let tag = try MastodonAPI.decoder.decode(TrendingTag.self, from: Data(json.utf8))
        XCTAssertEqual(tag.name, "Caturday")
        XCTAssertEqual(tag.recentUses, 250)
        XCTAssertEqual(TrendingTag(name: "x", history: nil).recentUses, 0)
    }
}
