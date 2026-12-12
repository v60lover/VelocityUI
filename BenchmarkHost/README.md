# BenchmarkHost

Multi-runtime scroll benchmark comparing SwiftUI (LazyVStack + List), UICollectionView, Texture, and VelocityUI.

## Setup

`BenchmarkHost.xcodeproj` is a **generated build artifact** — it is not checked in
(see `.gitignore`). The checked-in source of truth is `project.yml`
([XcodeGen](https://github.com/yonaskolb/XcodeGen) spec). Generate the project
before opening it in Xcode or building from the command line:

```sh
brew install xcodegen   # once
cd BenchmarkHost
xcodegen generate
```

Re-run `xcodegen generate` any time a file is added, removed, or moved under
`Sources/` or `Tests/` — the project picks it up automatically, no manual
pbxproj editing. `scripts/run.sh` and `scripts/ci.sh` regenerate it for you.

Texture is vendored locally at `Vendor/Texture` (gitignored — not checked
in) with a one-line fix to `ASTextLayout.mm` (Texture 3.0.3 mangles an
upstream ternary into a `-Wparentheses` hard error under Clang 16). Because
the fix lives in the vendored source itself, every build path — `run.sh`,
`ci.sh`, plain `xcodebuild`, or ⌘R in Xcode — works with no manual patch
step. `Vendor/Texture` is a temporary local workaround until the fix is
published to a hosted fork; see `VelocityUI-8dz`. If `Vendor/Texture` is
missing (fresh checkout on another machine), see that issue for how to
regenerate it.

A second local edit turns on Texture's video nodes: `Source/Base/ASAvailability.h`
sets `AS_USE_VIDEO` to `1` (upstream default `0`), which the "Texture — Video feed"
screen needs for `ASVideoNode`. Re-apply it when regenerating `Vendor/Texture`.

## Launch Arguments

| Argument | Values | Default |
|----------|--------|---------|
| `--runtime` | `velocityui`, `swiftui-lazyvstack`, `swiftui-list`, `uicollectionview`, `texture` | (picker shown) |
| `--image-mode` | `idiomatic`, `raw` | `idiomatic` |
| `--velocity-profile` | `slow`, `medium`, `max` | `medium` |
| `--scenario` | `cold`, `warm`, `slow-scroll-first-three-items` | `warm` |
| `--items` | integer | `100` |
| `--cell` | `light`, `post`, `heavy` | `light` |

## Scenarios

| Scenario | Description |
|----------|-------------|
| `cold` | Fresh process, no warm-up, measurement starts immediately |
| `warm` | 1s process-settle delay; first 1s of frames discarded from stats |
| `slow-scroll-first-three-items` | Slow-read (300 pt/s) scroll from offset 0. Measures gray→image transitions for the first 3 items. VelocityUI should show `grayToImageTransitionCount = 0` once prefetch lands. Run with `--scenario slow-scroll-first-three-items --runtime velocityui`. |

## Cells

| Cell | What one row is |
|------|-----------------|
| `light` | One photo. The original feed, kept so older results stay comparable. Note: the VelocityUI screen also shows a caption, a read-more token and a video every fourth row, which the other runtimes do not. |
| `post` | A social-feed post, the same in all five runtimes: 36pt round avatar, name and time, 1-10 lines of text with mentions, hashtags, links and emoji, 0-4 photos (one photo keeps its shape, 2-4 share a 16:9 grid), an actions row with counts, a hairline. Every third post shows a muted looping 16:9 video instead of photos, with a poster until playback starts; it plays only while on screen. Clips are local files (`scripts/PostVideos/fetch.sh` downloads them once into the gitignored `Resources/PostVideos`; `run.sh --cell post` runs it), so no video streams during a run. Data comes from `PostDataset` (fixed seed). In `run.sh`, `--cell post` writes to `results/<stamp>-post`. |

| `heavy` | The post cell with more work in every row: in place of the photos or video, a horizontal shelf of 6-10 cards (photo and video alternating; a shelf video plays while its card is on screen), 30-120 tokens of rich text (bold, italic, inline code in Menlo, Arabic, Hindi, Japanese, Cyrillic, multi-codepoint emoji) and ten reaction chips in two rows. Same authors and counts as `post`. |

**Post and heavy cells are out of the box.** The point is to compare what each engine gives a team that adds nothing: no third-party image library, no prefetching, no tuned working range, no custom rounding. `--image-mode` does not apply to them.

Each runtime builds the post cell with its own stock parts: SwiftUI stacks with `Text(AttributedString)` and `AsyncImage`; a self-sizing Auto Layout `UICollectionViewCell` with `UILabel`, images from `URLSession` + `UIImage(data:)`, no prefetching; a Texture `ASCellNode` with layout specs, `ASTextNode`, `ASNetworkImageNode` and default range tuning; the VelocityUI DSL with its default prefetch window. The heavy shelf is `ScrollView(.horizontal)` + `LazyHStack`, a nested horizontal `UICollectionView`, a nested `ASCollectionNode`, and `ShelfNode`. Video: SwiftUI and UIKit use `AVQueuePlayer` + `AVPlayerLooper` in an `AVPlayerLayer`, started in `onAppear` / `willDisplay` and torn down in `onDisappear` / `didEndDisplaying`; Texture uses `ASVideoNode`; VelocityUI uses `AsyncVideoNode` with `.onVisible` autoplay.

## Known Asymmetries

The following asymmetries cannot be removed by the harness and must be accounted for when interpreting results:

- **SwiftUI List** performs its own diffing on each update; UICollectionView and VelocityUI do not.
- **UICollectionView prefetch** is enabled by default; Texture's prefetch is controlled by ASRangeController with different heuristics.
- **Idiomatic image pipeline** differs per runtime: Nuke (SwiftUI/UICollectionView), PINRemoteImage (Texture), ImageActor (VelocityUI). Same-pipeline mode removes this variable.
- **ProMotion (120Hz)** devices may show different hitches-per-1000-frames vs 60Hz devices; always report device SKU with results.
- Simulator numbers are diagnostic only — not reportable.
- **Post cell, VelocityUI photo grid:** `HStackNode` gives each non-text child all the width still free, so photos side by side get explicit frames computed from the screen width once. The other runtimes split the width with their own layout systems on every layout pass.
- **Post cell, rounding:** SwiftUI uses `clipShape`, UIKit and Texture use `cornerRadius` + clipping (an offscreen pass), VelocityUI rounds at decode time. Each is the runtime's stock way.
- **Post cell, image caching:** SwiftUI's `AsyncImage` and UIKit's `URLSession` rely only on `URLCache.shared`; Texture uses PINRemoteImage's cache; VelocityUI uses its `ImageActor`. That difference is part of what each engine gives out of the box.
- **Post cell, video players:** SwiftUI, UIKit and Texture create a player per on-screen video (Texture's `ASVideoNode` per cell node); VelocityUI reuses players from a per-feed pool of at most 3. Video is rounded by clipping the player layer in every runtime, since a video cannot be rounded at decode time.
- **Post cell, GIF:** not included yet. An idiomatic GIF in SwiftUI needs a third-party library, which is a separate fairness choice.
