// AsyncVideoNodeTests.swift

import XCTest
@_spi(Diagnostics) @testable import VelocityUI

final class AsyncVideoNodeTests: XCTestCase {
    private let url = URL(string: "https://example.com/v.m3u8")!
    private let poster = URL(string: "https://example.com/p.jpg")!

    @MainActor func testFlatten_mapsAllFields() {
        let thumb = Data([0xFF, 0xD8, 0xFF])
        let node = AsyncVideoNode(
            url: url, posterURL: poster, aspectRatio: 1.77, contentMode: .fill,
            thumbnailData: thumb, blurHash: "L6PZfSi_.AyE_3t7t7R**0o#DgR4"
        )
        .autoplay(.onVisible(threshold: 0.7)).muted(false).loop(true).cornerRadius(12)
        let table = flatten(VStackNode { node }, itemID: "i")
        guard case .video(let d) = table.nodes[1] else { return XCTFail("expected .video") }
        XCTAssertEqual(d.url, url)
        XCTAssertEqual(d.posterURL, poster)
        XCTAssertEqual(d.aspectRatio ?? 0, 1.77, accuracy: 0.001)
        XCTAssertEqual(d.contentMode, VContentMode.fill.rawValue)
        XCTAssertEqual(d.cornerRadius, 12)
        XCTAssertEqual(d.autoplayThreshold ?? 0, 0.7, accuracy: 0.001)
        XCTAssertFalse(d.muted)
        XCTAssertTrue(d.loopEnabled)
        XCTAssertEqual(d.thumbnailData, thumb)
        XCTAssertEqual(d.blurHash, "L6PZfSi_.AyE_3t7t7R**0o#DgR4")
        XCTAssertEqual(d.layoutHash, node.layoutHash)
        XCTAssertEqual(d.appearanceHash, node.appearanceHash)
    }

    @MainActor func testDefaults_neverAutoplay_muted_noLoop() {
        let table = flatten(VStackNode { AsyncVideoNode(url: url) }, itemID: "i")
        guard case .video(let d) = table.nodes[1] else { return XCTFail("expected .video") }
        XCTAssertNil(d.autoplayThreshold)
        XCTAssertTrue(d.muted)
        XCTAssertFalse(d.loopEnabled)
    }

    func testAutoplay_thresholdIsClamped() {
        XCTAssertEqual(VideoAutoplay.onVisible(threshold: 1.5).threshold, 1)
        XCTAssertEqual(VideoAutoplay.onVisible(threshold: -1).threshold, 0)
        XCTAssertNil(VideoAutoplay.never.threshold)
        XCTAssertEqual(VideoAutoplay.onVisible().threshold ?? 0, 0.6, accuracy: 0.001)
    }

    func testAppearanceFieldsDoNotAffectLayoutHash() {
        let base = AsyncVideoNode(url: url, aspectRatio: 1.5)
        let variants: [(String, AsyncVideoNode)] = [
            ("muted", base.muted(false)),
            ("loop", base.loop(true)),
            ("autoplay", base.autoplay(.onVisible(threshold: 0.5))),
            ("cornerRadius", base.cornerRadius(8)),
            ("blurHash", AsyncVideoNode(url: url, aspectRatio: 1.5, blurHash: "abc")),
            ("poster", AsyncVideoNode(url: url, posterURL: poster, aspectRatio: 1.5)),
        ]
        for (name, v) in variants {
            XCTAssertEqual(base.layoutHash, v.layoutHash, "\(name) is appearance-only")
            XCTAssertNotEqual(base.appearanceHash, v.appearanceHash, "\(name) must change appearanceHash")
        }
    }

    func testGeometryFieldsChangeLayoutHash() {
        let base = AsyncVideoNode(url: url, aspectRatio: 1.5)
        XCTAssertNotEqual(base.layoutHash, AsyncVideoNode(url: url, aspectRatio: 2).layoutHash)
        XCTAssertNotEqual(base.layoutHash, AsyncVideoNode(url: url, aspectRatio: 1.5, contentMode: .fill).layoutHash)
        XCTAssertNotEqual(base.layoutHash, AsyncVideoNode(url: nil, aspectRatio: 1.5).layoutHash)
    }

    @MainActor func testBlockContract_aspectRatioGeometryAndGenerationAdvances() throws {
        func contract(_ node: AsyncVideoNode) throws -> BlockRenderContract {
            let table = flatten(node, itemID: "i")
            return try XCTUnwrap(table.blockRenderContract(at: 0, itemID: "i"))
        }
        let a = try contract(AsyncVideoNode(url: url, aspectRatio: 2))
        let b = try contract(AsyncVideoNode(url: url, aspectRatio: 2).muted(false))
        guard case .aspectRatio(2) = a.geometry else { return XCTFail("aspect ratio geometry expected") }
        XCTAssertEqual(a.geometryHash, b.geometryHash)
        XCTAssertNotEqual(a.appearanceHash, b.appearanceHash)
        XCTAssertNotEqual(a.contentRequest?.generation, b.contentRequest?.generation)
        guard case .video? = a.contentRequest?.kind else { return XCTFail("video content request expected") }
    }

    @MainActor func testMeasure_parityWithImageForSameAspectRatio() async {
        let pool = TextMeasurementPool()
        for ratio in [CGFloat(16.0 / 9.0), 1, 0.5] {
            let v = await measureNode(flatten(AsyncVideoNode(url: url, aspectRatio: ratio), itemID: "v"),
                                      nodeIndex: 0, width: 375, textPool: pool)
            let i = await measureNode(flatten(AsyncImageNode(url: url, aspectRatio: ratio), itemID: "i"),
                                      nodeIndex: 0, width: 375, textPool: pool)
            XCTAssertEqual(v.totalFrame, i.totalFrame, "ratio \(ratio)")
        }
    }

    @MainActor func testMeasure_noAspectRatioIsSquareLikeImage() async {
        let pool = TextMeasurementPool()
        let v = await measureNode(flatten(AsyncVideoNode(url: nil), itemID: "v"),
                                  nodeIndex: 0, width: 300, textPool: pool)
        XCTAssertEqual(v.totalFrame.size, CGSize(width: 300, height: 300))
    }
}
