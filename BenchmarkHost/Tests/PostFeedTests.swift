// PostFeedTests.swift

import XCTest
@testable import BenchmarkHost

@MainActor
final class PostFeedTests: XCTestCase {

    func testSameSeedGivesSamePosts() {
        XCTAssertEqual(PostDataset.generate(count: 200), PostDataset.generate(count: 200))
        XCTAssertNotEqual(PostDataset.generate(count: 50, seed: 1), PostDataset.generate(count: 50, seed: 2))
    }

    func testSpansCoverTheirTokens() {
        for post in PostDataset.generate(count: 300) {
            let utf16 = Array(post.body.utf16)
            var cursor = 0
            for span in post.spans {
                XCTAssertGreaterThanOrEqual(span.location, cursor, "spans are sorted and disjoint")
                XCTAssertLessThanOrEqual(span.location + span.length, utf16.count)
                let token = String(decoding: utf16[span.location..<span.location + span.length], as: UTF16.self)
                switch span.kind {
                case .mention: XCTAssertTrue(token.hasPrefix("@"), token)
                case .hashtag: XCTAssertTrue(token.hasPrefix("#"), token)
                case .link: XCTAssertTrue(token.contains("/"), token)
                case .bold, .italic, .code: XCTFail("the post cell has no rich spans: \(token)")
                }
                cursor = span.location + span.length
            }
        }
    }

    func testDatasetMixesTextLengthsAndPhotoCounts() {
        let posts = PostDataset.generate(count: 500)
        let counts = Set(posts.map(\.media.count))
        XCTAssertEqual(counts, [0, 1, 2, 3, 4])
        let words = posts.map { $0.body.split(separator: " ").count }
        XCTAssertLessThanOrEqual(words.min() ?? 0, 10)
        XCTAssertGreaterThanOrEqual(words.max() ?? 0, 80)
        XCTAssertTrue(posts.contains { !$0.spans.isEmpty })
    }

    func testEveryThirdPostCarriesALocalVideoAndNoPhotos() {
        let posts = PostDataset.generate(count: 30)
        for post in posts {
            if post.id % 3 == 2 {
                let video = try! XCTUnwrap(post.video)
                XCTAssertTrue(post.media.isEmpty)
                XCTAssertTrue(video.url.isFileURL, "videos must never stream during a run")
                XCTAssertTrue(video.posterURL.isFileURL)
            } else {
                XCTAssertNil(post.video)
            }
        }
        XCTAssertEqual(Set(posts.compactMap(\.video?.url)).count, PostVideoLibrary.clipCount)
    }

    func testVideoClipsAreBundled() {
        XCTAssertTrue(PostVideoLibrary.isInstalled, "run scripts/PostVideos/fetch.sh before building")
    }

    func testGridTilesFillTheBoxWithoutOverlap() {
        let width: CGFloat = 300
        let aspect: CGFloat = 16.0 / 9.0
        let height = (width / aspect).rounded()
        for count in 1...4 {
            let frames = PostMediaGrid.frames(count: count, width: width, aspect: aspect)
            XCTAssertEqual(frames.count, count)
            let gaps = CGFloat(count == 1 ? 0 : count == 4 ? 2 : count == 3 ? 2 : 1)
            let area = frames.reduce(0) { $0 + $1.width * $1.height }
            XCTAssertLessThanOrEqual(area, width * height)
            XCTAssertGreaterThanOrEqual(area, width * height - gaps * PostStyle.gridSpacing * width)
            for (i, a) in frames.enumerated() {
                XCTAssertTrue(CGRect(x: 0, y: 0, width: width, height: height).contains(a))
                for b in frames[(i + 1)...] { XCTAssertFalse(a.intersects(b), "tiles \(a) and \(b) overlap") }
            }
        }
    }

    func testSinglePhotoKeepsItsShapeWithinLimits() {
        func media(_ r: Double) -> [PostItem.Media] { [.init(url: URL(string: "https://x")!, aspectRatio: r)] }
        XCTAssertEqual(PostMediaGrid.boxAspect(media(1.5)), 1.5)
        XCTAssertEqual(PostMediaGrid.boxAspect(media(0.5)), 0.8)
        XCTAssertEqual(PostMediaGrid.boxAspect(media(3)), 2)
        XCTAssertEqual(PostMediaGrid.boxAspect(media(1) + media(1)), 16.0 / 9.0)
    }

    func testEveryRuntimeBuildsAndShowsItsPostFeed() {
        let posts = PostDataset.generate(count: 30)
        let runtimes: [LaunchArguments.Runtime] = [.velocityUI, .swiftUILazyVStack, .swiftUIList, .uiCollectionView, .texture]
        for runtime in runtimes {
            let vc = PostFeedFactory.make(runtime: runtime, posts: posts, imageSource: RawImageSource(), harness: BenchmarkHarness())
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
            window.rootViewController = vc
            window.makeKeyAndVisible()
            vc.view.layoutIfNeeded()
            XCTAssertNotNil(vc.view.firstScrollView, "\(runtime) must host a scroll view the orchestrator can drive")
            window.isHidden = true
        }
    }
}
