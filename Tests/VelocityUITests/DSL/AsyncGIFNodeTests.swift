// AsyncGIFNodeTests.swift

import XCTest
@_spi(Diagnostics) @testable import VelocityUI

final class AsyncGIFNodeTests: XCTestCase {
    private let url = URL(string: "https://example.com/a.gif")!

    @MainActor func testFlatten_mapsAllFields() {
        let thumb = Data([0xFF, 0xD8, 0xFF])
        let node = AsyncGIFNode(
            url: url, aspectRatio: 1.5, contentMode: .fill, cornerRadius: 12,
            thumbnailData: thumb, blurHash: "L6PZfSi_.AyE_3t7t7R**0o#DgR4"
        )
        .autoplay(false).loopCount(3)
        let table = flatten(VStackNode { node }, itemID: "i")
        guard case .gif(let d) = table.nodes[1] else { return XCTFail("expected .gif") }
        XCTAssertEqual(d.url, url)
        XCTAssertEqual(d.aspectRatio ?? 0, 1.5, accuracy: 0.001)
        XCTAssertEqual(d.contentMode, VContentMode.fill.rawValue)
        XCTAssertEqual(d.cornerRadius, 12)
        XCTAssertFalse(d.autoplay)
        XCTAssertEqual(d.loopCount, 3)
        XCTAssertEqual(d.thumbnailData, thumb)
        XCTAssertEqual(d.blurHash, "L6PZfSi_.AyE_3t7t7R**0o#DgR4")
        XCTAssertEqual(d.layoutHash, node.layoutHash)
        XCTAssertEqual(d.appearanceHash, node.appearanceHash)
    }

    @MainActor func testDefaults_autoplayOn_loopForever() {
        let table = flatten(VStackNode { AsyncGIFNode(url: url) }, itemID: "i")
        guard case .gif(let d) = table.nodes[1] else { return XCTFail("expected .gif") }
        XCTAssertTrue(d.autoplay)
        XCTAssertEqual(d.loopCount, 0)
        XCTAssertEqual(d.cornerRadius, 0)
    }

    func testLoopCount_negativeClampsToForever() {
        XCTAssertEqual(AsyncGIFNode(url: url).loopCount(-4).loopCount, 0)
    }

    func testAppearanceFieldsDoNotAffectLayoutHash() {
        let base = AsyncGIFNode(url: url, aspectRatio: 1.5)
        let variants: [(String, AsyncGIFNode)] = [
            ("autoplay", base.autoplay(false)),
            ("loopCount", base.loopCount(2)),
            ("cornerRadius", AsyncGIFNode(url: url, aspectRatio: 1.5, cornerRadius: 8)),
            ("blurHash", AsyncGIFNode(url: url, aspectRatio: 1.5, blurHash: "abc")),
            ("thumbnail", AsyncGIFNode(url: url, aspectRatio: 1.5, thumbnailData: Data([1]))),
        ]
        for (name, v) in variants {
            XCTAssertEqual(base.layoutHash, v.layoutHash, "\(name) is appearance-only")
            XCTAssertNotEqual(base.appearanceHash, v.appearanceHash, "\(name) must change appearanceHash")
        }
    }

    func testGeometryFieldsChangeLayoutHash() {
        let base = AsyncGIFNode(url: url, aspectRatio: 1.5)
        XCTAssertNotEqual(base.layoutHash, AsyncGIFNode(url: url, aspectRatio: 2).layoutHash)
        XCTAssertNotEqual(base.layoutHash, AsyncGIFNode(url: url, aspectRatio: 1.5, contentMode: .fill).layoutHash)
        XCTAssertNotEqual(base.layoutHash, AsyncGIFNode(url: nil, aspectRatio: 1.5).layoutHash)
    }

    @MainActor func testBlockContract_aspectRatioGeometryAndGenerationAdvances() throws {
        func contract(_ node: AsyncGIFNode) throws -> BlockRenderContract {
            try XCTUnwrap(flatten(node, itemID: "i").blockRenderContract(at: 0, itemID: "i"))
        }
        let a = try contract(AsyncGIFNode(url: url, aspectRatio: 2))
        let b = try contract(AsyncGIFNode(url: url, aspectRatio: 2, cornerRadius: 6))
        guard case .aspectRatio(2) = a.geometry else { return XCTFail("aspect ratio geometry expected") }
        XCTAssertEqual(a.geometryHash, b.geometryHash)
        XCTAssertNotEqual(a.appearanceHash, b.appearanceHash)
        XCTAssertNotEqual(a.contentRequest?.generation, b.contentRequest?.generation)
        guard case .gif? = a.contentRequest?.kind else { return XCTFail("gif content request expected") }
    }

    @MainActor func testMeasure_parityWithImageForSameAspectRatio() async {
        let pool = TextMeasurementPool()
        for ratio in [CGFloat(16.0 / 9.0), 1, 0.5] {
            let g = await measureNode(flatten(AsyncGIFNode(url: url, aspectRatio: ratio), itemID: "g"),
                                      nodeIndex: 0, width: 375, textPool: pool)
            let i = await measureNode(flatten(AsyncImageNode(url: url, aspectRatio: ratio), itemID: "i"),
                                      nodeIndex: 0, width: 375, textPool: pool)
            XCTAssertEqual(g.totalFrame, i.totalFrame, "ratio \(ratio)")
        }
    }

    @MainActor func testMeasure_noAspectRatioIsSquareLikeImage() async {
        let g = await measureNode(flatten(AsyncGIFNode(url: nil), itemID: "g"),
                                  nodeIndex: 0, width: 300, textPool: TextMeasurementPool())
        XCTAssertEqual(g.totalFrame.size, CGSize(width: 300, height: 300))
    }
}
