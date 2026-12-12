<p align="center">
  <img src="assets/velocityui-icon.png" alt="VelocityUI" width="160" height="160">
</p>

<h1 align="center">VelocityUI</h1>

[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](https://www.swift.org)
[![Platform](https://img.shields.io/badge/Platform-iOS%2017%2B-1575F9?logo=apple&logoColor=white)](https://developer.apple.com/ios/)
[![SPM](https://img.shields.io/badge/SwiftPM-compatible-brightgreen?logo=swift&logoColor=white)](https://www.swift.org/package-manager/)
[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](LICENSE)
[![Status](https://img.shields.io/badge/status-pre--1.0-yellow.svg)](CHANGELOG.md)

**High-performance scrolling feeds and grids for iOS, built in Swift 6.**

VelocityUI is Texture rebuilt with Swift Concurrency and a SwiftUI-style DSL. Feeds mix images,
GIFs, video and styled text without dropping frames: layout runs off the main thread, the scroll
path never awaits, and every cell is a pooled `CALayer` (no `UICollectionView`, no `UIView` per
cell).

> **Getting ready for 1.0 (`0.5.0`).** Everything planned for 1.0 is built and the public API has
> been reviewed. Small API changes are still possible until the `1.0.0` tag. Release notes:
> [`CHANGELOG.md`](CHANGELOG.md).

## Install

iOS 17+, Swift 6, Swift Package Manager. No third-party dependencies.

```swift
dependencies: [
    .package(url: "https://github.com/v60lover/VelocityUI.git", from: "0.5.0")
]
```

## A minimal feed

```swift
import SwiftUI
import VelocityUI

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
```

`AsyncFeed` is a regular SwiftUI view. Changing `items` animates inserts and removals by default
(`.itemAnimation(nil)` turns that off). Pass a `GridLayout` for multi-column grids.

The example above is compiled by the test suite (`Tests/VelocityUITests/DSL/ReadmeExampleTests.swift`),
so it always matches the current API.

## Limitations in 1.0

These are not supported in 1.0:

- Right-to-left text and layout.
- An inverted, chat-style feed that grows from the bottom.
- Masonry (Pinterest-style) layout, sectioned grids with headers, and custom layout strategies.
  Layouts are `.vertical(...)` and `.grid(...)`.
- Pinch to change the number of grid columns.
- Lottie animations.
- `HostingNode` views (custom `UIView`s) need a size up front, and only a few are live at once
  (6 by default). Views waiting their turn show a placeholder.

## Versioning

VelocityUI follows [Semantic Versioning](https://semver.org). From 1.0, everything you can see with
a plain `import VelocityUI` is stable: it only changes in a breaking way in 2.0. Declarations behind
`@_spi(Diagnostics)` are for benchmarks and debugging and may change in any release. Before 1.0, a
minor release may still break the API; [`CHANGELOG.md`](CHANGELOG.md) lists every break.

## Examples

- [`Examples/MastodonClient`](Examples/MastodonClient): a Threads-style Mastodon client.
- [`BenchmarkHost`](BenchmarkHost): side-by-side scroll benchmarks against other frameworks.

## Learn more

- [`ARCHITECTURE.md`](ARCHITECTURE.md): how the four layers fit together.
- [`ARCHITECTURE-RULES.md`](ARCHITECTURE-RULES.md): hard size and structure rules, checked in CI.
- [`COMPARISON.md`](COMPARISON.md): how VelocityUI compares to Texture, SwiftUI and others.

## License

Apache 2.0. See [`LICENSE`](LICENSE) and [`NOTICE`](NOTICE).
