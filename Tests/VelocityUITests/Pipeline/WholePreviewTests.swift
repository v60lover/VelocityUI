// WholePreviewTests.swift

#if canImport(UIKit)
import XCTest
import CoreGraphics
@testable import VelocityUI

/// A `.fill` image is decoded whole (capped) and the cell shows its centre through `contentsRect`.
final class WholePreviewTests: XCTestCase {
    private let square = CGSize(width: 130, height: 130)

    func testTallFillPhotoKeepsItsWholeHeight() {
        let size = wholePreviewSize(slot: square, source: CGSize(width: 1000, height: 3000), mode: .fill, cornerRadius: 0)
        XCTAssertEqual(size.width, 130, accuracy: 0.01)
        XCTAssertEqual(size.height, 390, accuracy: 0.01)
    }

    func testPanoramaIsCappedAtThreeSlotLengths() {
        let size = wholePreviewSize(slot: square, source: CGSize(width: 10_000, height: 1000), mode: .fill, cornerRadius: 0)
        XCTAssertEqual(size.width, 390, accuracy: 0.01)
        XCTAssertEqual(size.height, 130, accuracy: 0.01)
    }

    func testRoundedFitAndUnknownSourcesKeepTheSlot() {
        let tall = CGSize(width: 1000, height: 3000)
        XCTAssertEqual(wholePreviewSize(slot: square, source: tall, mode: .fill, cornerRadius: 8), square)
        XCTAssertEqual(wholePreviewSize(slot: square, source: tall, mode: .fit, cornerRadius: 0), square)
        XCTAssertEqual(wholePreviewSize(slot: square, source: nil, mode: .fill, cornerRadius: 0), square)
    }

    func testCenterCropOfATallImageIsItsMiddleThird() {
        let crop = RenderCell.centerCrop(image: CGSize(width: 260, height: 780), slot: square)
        XCTAssertEqual(crop.minX, 0, accuracy: 0.001)
        XCTAssertEqual(crop.width, 1, accuracy: 0.001)
        XCTAssertEqual(crop.minY, 1.0 / 3, accuracy: 0.001)
        XCTAssertEqual(crop.height, 1.0 / 3, accuracy: 0.001)
    }

    func testCenterCropOfAWideImageIsItsMiddleHalf() {
        let crop = RenderCell.centerCrop(image: CGSize(width: 520, height: 260), slot: square)
        XCTAssertEqual(crop.minX, 0.25, accuracy: 0.001)
        XCTAssertEqual(crop.width, 0.5, accuracy: 0.001)
    }

    func testMatchingOrRoundedOffAspectShowsTheWholeImage() {
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        XCTAssertEqual(RenderCell.centerCrop(image: CGSize(width: 260, height: 260), slot: square), unit)
        XCTAssertEqual(RenderCell.centerCrop(image: CGSize(width: 261, height: 260), slot: square), unit,
                       "A pixel of rounding must not crop")
    }
}
#endif
