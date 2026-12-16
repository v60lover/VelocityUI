// RenderCellImageCropTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@testable import VelocityUI

/// A real `.fill` image may be a whole preview larger than its slot; the layer shows the slot's
/// centre through `contentsRect`. Placeholders and other content always show whole.
@MainActor
final class RenderCellImageCropTests: XCTestCase {
    private let slot = CGRect(x: 0, y: 0, width: 130, height: 130)
    private let unit = CGRect(x: 0, y: 0, width: 1, height: 1)

    private func imageFragment(id: Int, blurHash: String? = nil) -> Fragment {
        Fragment(id: id, content: .image(ImageDescriptor(
            url: nil, aspectRatio: 1.0, contentMode: 0, cornerRadius: 0,
            layoutHash: id, appearanceHash: id, thumbnailData: nil, blurHash: blurHash
        )), frame: slot)
    }

    private func image(width: Int, height: Int) -> CGImage {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!.makeImage()!
    }

    private func layer(of cell: RenderCell, fragment: Fragment) -> CALayer? {
        cell.sublayers[cell.layerIdentity(for: fragment)]
    }

    func testDeliveredTallImageShowsItsMiddleThird() throws {
        let cell = RenderCell()
        let fragment = imageFragment(id: 0)
        cell.applyLayout([fragment])
        cell.applyContent(id: 0, image: image(width: 260, height: 780), for: AnyHashable("item"))
        let sub = try XCTUnwrap(layer(of: cell, fragment: fragment))
        XCTAssertEqual(sub.contentsRect.minY, 1.0 / 3, accuracy: 0.001)
        XCTAssertEqual(sub.contentsRect.height, 1.0 / 3, accuracy: 0.001)

        // A relayout (same fragment) keeps the crop for the image it still shows.
        cell.applyLayout([fragment])
        XCTAssertEqual(sub.contentsRect.height, 1.0 / 3, accuracy: 0.001)
    }

    func testBlurHashPlaceholderStretchesWhole() throws {
        let cell = RenderCell()
        let fragment = imageFragment(id: 0, blurHash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj")
        cell.applyLayout([fragment])
        let sub = try XCTUnwrap(layer(of: cell, fragment: fragment))
        XCTAssertNotNil(sub.contents, "Precondition: the BlurHash placeholder painted")
        XCTAssertEqual(sub.contentsRect, unit)
    }

    func testReusedLayerForOtherContentShowsWhole() throws {
        let cell = RenderCell()
        let fragment = imageFragment(id: 0)
        cell.applyLayout([fragment])
        cell.applyContent(id: 0, image: image(width: 260, height: 780), for: AnyHashable("item"))
        cell.applyLayout([Fragment(id: 0, content: .geometry, frame: slot)])
        let sub = try XCTUnwrap(layer(of: cell, fragment: fragment))
        XCTAssertEqual(sub.contentsRect, unit, "A layer that leaves image content must drop the crop")
    }
}
#endif
