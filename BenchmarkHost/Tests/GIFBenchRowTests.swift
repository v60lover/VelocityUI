// GIFBenchRowTests.swift

import ImageIO
import XCTest
@testable import BenchmarkHost

final class GIFBenchRowTests: XCTestCase {
    private let items = BenchmarkDataset.generate(count: 30)
    private let gifs = (0..<4).map { URL(fileURLWithPath: "/tmp/gif-\($0).gif") }

    func testGridIsSquareGIFTilesCyclingTheFixtureSet() {
        let rows = GIFBenchRow.make(mode: .grid, items: items, gifs: gifs)
        XCTAssertEqual(rows.count, GIFBenchRow.gridTiles)
        for (index, row) in rows.enumerated() {
            guard case .gif(_, let url, let ratio) = row else { return XCTFail("tile \(index) is not a GIF") }
            XCTAssertEqual(url, gifs[index % gifs.count])
            XCTAssertEqual(ratio, 1)
        }
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count, "ids are unique")
    }

    func testFeedPutsTwoGIFRowsBeforeEveryPhotoRow() {
        let rows = GIFBenchRow.make(mode: .feed, items: items, gifs: gifs)
        XCTAssertEqual(rows.count, items.count * 3)
        for (index, row) in rows.enumerated() {
            let isPhoto: Bool
            if case .photo = row { isPhoto = true } else { isPhoto = false }
            XCTAssertEqual(isPhoto, index % 3 == 2, "row \(index)")
        }
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count, "ids are unique")
    }

    /// The fixtures are real animated GIFs: the frame count and delay the HUD numbers assume.
    func testGeneratedFixturesAreAnimatedGIFsWithTheExpectedTiming() throws {
        let urls = try GIFFixtureFactory.urls()
        XCTAssertEqual(urls.count, GIFFixtureFactory.count)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(urls[0] as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), GIFFixtureFactory.frames)
        let props = CGImageSourceCopyPropertiesAtIndex(source, 1, nil) as? [CFString: Any]
        let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? 0
        XCTAssertEqual(delay, GIFFixtureFactory.frameDelay, accuracy: 0.005)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, GIFFixtureFactory.side)
    }
}
