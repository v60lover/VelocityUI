// ReadmeExampleTests.swift

import SwiftUI
import VelocityUI
import XCTest

// README-BEGIN
struct Post: Identifiable, Sendable, Equatable {
    let id: UUID
    let imageURL: URL
    let caption: String
}

struct PostCell: RenderView {
    let post: Post

    var renderBody: some RenderNode {
        VStackNode(alignment: .leading, spacing: 8) {
            AsyncImageNode(url: post.imageURL, aspectRatio: 4.0 / 3.0)
            TextNode(post.caption, font: .body)
        }
    }
}

struct FeedScreen: View {
    let posts: [Post]
    @State private var env = RenderEnvironment()   // create once per feed

    var body: some View {
        AsyncFeed(items: posts, environment: env) { PostCell(post: $0) }
            .prefetchScreens(leading: 2, trailing: 1)
            .onTap { post, _ in print("tapped \(post.id)") }
    }
}
// README-END

/// The README's minimal feed, compiled with a plain `import VelocityUI` so it can only use public API.
@MainActor
final class ReadmeExampleTests: XCTestCase {
    func testReadmeFeedMountsInAWindow() {
        let posts = (0..<3).map {
            Post(id: UUID(), imageURL: URL(string: "https://example.invalid/\($0).jpg")!, caption: "Post \($0)")
        }
        let host = UIHostingController(rootView: FeedScreen(posts: posts))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        XCTAssertNotNil(host.view.firstSubview(ofType: UIScrollView.self), "the feed should mount a scroll view")
        window.isHidden = true
    }

    /// Fails when README.md's example drifts from the compiled copy above.
    func testReadmeCodeMatchesThisFile() throws {
        let here = URL(fileURLWithPath: #filePath)
        let root = here.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        guard let readme = try? String(contentsOf: root.appendingPathComponent("README.md"), encoding: .utf8),
              let source = try? String(contentsOf: here, encoding: .utf8) else {
            throw XCTSkip("README.md is not readable from this test host")
        }
        let compiled = try XCTUnwrap(Self.between("// README-BEGIN\n", "// README-END", in: source))
        let documented = try XCTUnwrap(Self.between("```swift\nimport SwiftUI\nimport VelocityUI\n\n", "```", in: readme))
        XCTAssertEqual(documented, compiled, "README's minimal feed must match ReadmeExampleTests.swift")
    }

    private static func between(_ start: String, _ end: String, in text: String) -> String? {
        guard let a = text.range(of: start), let b = text.range(of: end, range: a.upperBound..<text.endIndex) else {
            return nil
        }
        return String(text[a.upperBound..<b.lowerBound])
    }
}

private extension UIView {
    func firstSubview<T: UIView>(ofType type: T.Type) -> T? {
        for sub in subviews {
            if let hit = sub as? T ?? sub.firstSubview(ofType: type) { return hit }
        }
        return nil
    }
}
