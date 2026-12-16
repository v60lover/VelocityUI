# Changelog

All notable changes to VelocityUI are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
Releases before 1.0 (`0.x`) could include breaking API changes in a minor version.

## [Unreleased]

### Planned
- Sectioned grids.

## [1.1.0] — 2026-12-16

Zoom transitions, Instagram and Pinterest style: a post grows out of its feed cell into a full
screen detail and shrinks back into the cell. No breaking changes.

### Added
- **Zoom transition**: `.zoomSource(_:)` on a feed and `.zoomDetail(item:source:content:)` on a
  SwiftUI view open a detail out of the tapped cell and close it back into that cell. The cell stays
  hidden while the detail is open.
- **Drag to dismiss**: drag the detail right or down; it follows the finger and shrinks, and the
  feed shows through behind it. Let go far enough or fast enough and it lands in its cell; otherwise
  it springs back.
- **Close into the current item**: when the detail pages to another item, the close lands in that
  item's cell, scrolling the feed to it first. If the item is gone, the detail fades out in place.
- **Profile mode**: `.zoomDetail(item:source:destination:content:)` opens a grid into a vertical
  feed of the same items, scrolled to the tapped one. The close lands in the grid cell of the item
  that fills most of the screen.
- **Video handoff**: in profile mode, a playing video keeps playing through the open and the close
  on the same player, without restarting. The grid's other videos pause while the detail is open.
  Both feeds must share one `RenderEnvironment`.
- `FeedZoomSource` finds, snapshots, reveals and hides a feed item by its ID.
- `.zoomHero()`, `.zoomHero(id:)` and `ZoomHeroPlaceholder` mark the detail's photo, so the photo
  itself flies between the cell and the detail.
- Reduce Motion: the zoom becomes a short crossfade, and the drag moves the detail without
  shrinking it.

### Changed
- `.fill` images without rounded corners keep their whole preview and show the slot's center, so a
  zoom opens on the full photo. A tall photo in a square cell uses up to 3x the bitmap memory, 16:9
  about 1.8x; square photos and rounded images are unchanged.

## [1.0.0] — 2026-12-12

First stable release. VelocityUI is now a focused library for feeds, grids and shelves with images,
GIFs, video and styled text. From here, a breaking change to the public API means 2.0.

### Added
- **Shelves**: `ShelfNode` puts a horizontal scrolling row inside a vertical feed, with snap modes.
- **Video and GIFs**: `AsyncVideoNode` and `AsyncGIFNode` play in cells, start and stop with
  visibility, and show a poster first.
- **Custom views**: `HostingNode` hosts a `UIView`, a view controller or a SwiftUI view in a cell.
  `LiveLayerNode` hosts a custom `CALayer`.
- **New nodes and modifiers**: `IconNode`, `FlowStackNode`, `.padding`, `.background`, `.overlay`
  and `.animation(_:trigger:)`.
- **Gestures**: `onTap`, `onNodeTap`, `onDoubleTap`, `onLongPress` and `onLinkTap`.
- **Text**: tappable links, mentions and hashtags, text selection, and `readMore` for long text.
- **Feed behavior**: pull-to-refresh (`onRefresh`), animated insert and remove (`itemAnimation`),
  `contentPadding`, `warmUp`, and posts that stay in place when items change above them.
- **Grids**: `gridSpan` lets an item take more than one column.

### Changed (breaking)
- Public API reviewed for 1.0. Engine types (`NodeTable`, `Fragment`, `RenderPipeline`, caches,
  actors, `RenderCell`, layout providers and others) are now internal.
- `RenderEnvironment()` takes app settings only. Benchmark observers moved to
  `RenderEnvironment(diagnostics: RenderDiagnostics(...))`, available with
  `@_spi(Diagnostics) import VelocityUI`. The init that takes every collaborator is internal.
- `GridLayout` is a struct: `.vertical(...)` and `.grid(...)` work as before; `.custom` is gone.
- `MessageRole` and `TextNode.messageRole(_:)` are internal. `TextNode.init` no longer takes
  `blockID`.

### Removed
- Markdown, code blocks, tables and math. `MarkdownDocument`, the Markdown parser, tree-sitter
  highlighting, horizontal code/table scrolling and the vendored SwaTex math engine are gone, along
  with the tree-sitter, swift-markdown and SwaTex dependencies. The last version with them is on
  the `markdown-archive` branch. Plain and styled `TextNode` text (runs, bubbles, leading bars,
  rules, tiled tall paragraphs, selection) stays.
- Token streaming. The product is now a stable Texture alternative (feeds, grids, shelves, media,
  static rich text). `StreamingMarkdownController`, the hot-block rasterizer stores and the streaming
  delivery coordinator are gone.

## [0.5.0] — 2026-09-08

This release expands the streaming Markdown renderer and adds the lower-level layout and scroll
behavior needed for LLM-style chat feeds.

### Added
- **Markdown tables** — a `MarkdownTableNode`, cell layout and column-width solving, single-image
  table rasterization, and horizontal scrolling for tables wider than the viewport.
- **Inline and display math** — parser support for math delimiters, inline math attachments, and
  block math rasterization with horizontal scrolling for wide formulas.
- **More Markdown syntax** — autolinks and bare URLs, backslash escapes, task-list checkboxes,
  thematic rules, and styled blockquotes.
- **Chat message layout** — `TextNode.messageRole(_:)`, horizontal alignment and maximum-width
  controls, plus pre-rounded user-message backgrounds.
- **LLM tail following** — `TailFollowMode.llmChat`, a pinned trailing spacer, automatic
  scroll-to-bottom engagement, user-scroll disengagement and re-engagement, and display-paced
  critically damped animation.
- **Streaming reveal animation** — newly appended fragment tails fade in without restarting the
  already visible part of a block, while Reduce Motion keeps updates instant.
- **Raster diagnostics** — a feed-scoped observer for cache misses, repairs, evictions, and
  repaint failures without exposing rendered text.

### Changed
- Frozen bitmap budgeting now tracks actual raster artifacts instead of logical block counts.
- Raster reads, writes, promotion, repair, and eviction now share canonical `BlockKey`
  construction.
- Raster invalidation and replacement scheduling now happen atomically at the `RenderPipeline`
  actor boundary.
- The benchmark host now includes an LLM-chat mode and expanded streaming Markdown fixtures.
- Updated the public runtime version and installation guidance to `0.5.0` and refreshed the
  README with streaming-first examples and video-link placeholders.

### Fixed
- Detects missing raster artifacts and schedules asynchronous repair instead of leaving blank or
  stale content on screen.
- Prevents the loading placeholder from flashing on text-only streaming messages while keeping it
  for image, GIF, and video cells.
- Corrected table row heights, column widths, alignment, and math-block rendering edge cases.

## [0.4.0] — 2026-09-01

First tagged release. The four-layer engine works end-to-end and is covered by 130+ tests;
the public API is still moving.

### Added
- **Core engine** — four-layer architecture (DSL → off-main render pipeline → CALayer scroll
  container → media pipeline) with a single-instance `RenderEnvironment` composition root and
  no singletons.
- **Developer DSL** — `AsyncFeed`, `RenderView`, `@RenderNodeBuilder`, and the node set
  (`VStackNode`/`HStackNode`/`ZStackNode`, `TextNode`, `AsyncImageNode`, `AsyncGIFNode`,
  `AsyncVideoNode`, `SpacerNode`, `HostingNode`).
- **Scroll container** — pooled CALayer-backed cells with a fully synchronous scroll path,
  two-phase commit (geometry first, media second), and no `UICollectionView`.
- **Media pipeline** — `ImageActor`, `GIFActor`, `VideoController`, and `VideoPreparationActor`
  on custom `DispatchQueue`-backed executors; decode-time corner rounding and BGRA8888
  normalisation; BlurHash-style placeholder decode.
- **Layout** — grid/vertical `GridLayout`, ring-buffer `WorkingRange`, `LayoutCache`, and a
  pooled TextKit 2 `TextMeasurementPool`.
- **Streaming Markdown** — `IncrementalMarkdownParser` (block sealing + one hot block),
  validated against `swift-markdown` as a test-time differential parse oracle; streaming text
  rasterization that freezes sealed blocks to bitmap tiles.
- **Code blocks** — tree-sitter syntax highlighting (Swift, JavaScript, Python, JSON, Bash),
  two-layer streaming delivery (sealed body + live tail), and `UIScrollView`-like horizontal
  code scrolling with momentum and edge spring.
- **Tables** — GFM table parsing (grouped rows) with a column-width solver.
- **Math** — vendored pure-Swift LaTeX engine (SwaTex) rendering straight to `CGImage`.
- `VelocityUIVersion.current` runtime version constant.

### Notes
- Requires iOS 17+, Swift 6, Xcode 16+.
- Licensed under Apache-2.0.

[Unreleased]: https://github.com/v60lover/VelocityUI/compare/1.1.0...HEAD
[1.1.0]: https://github.com/v60lover/VelocityUI/compare/1.0.0...1.1.0
[1.0.0]: https://github.com/v60lover/VelocityUI/compare/12880cb...1.0.0
[0.5.0]: https://github.com/v60lover/VelocityUI/compare/0.4.0...0.5.0
[0.4.0]: https://github.com/v60lover/VelocityUI/releases/tag/0.4.0
