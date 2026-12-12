// DecoratedLayoutTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class DecoratedLayoutTests: XCTestCase {

    private let pool = TextMeasurementPool(capacity: 1)
    private let url = URL(string: "https://example.com/v.mp4")!
    private let blue = VColorDescriptor(red: 0, green: 0, blue: 1, alpha: 1)
    private let red = VColorDescriptor(red: 1, green: 0, blue: 0, alpha: 1)

    private func layout(_ node: any RenderNode, width: CGFloat = 300) async -> (NodeTable, ResolvedLayout, [Fragment]) {
        let table = flatten(node, itemID: "decorated")
        let layout = await measureNode(table, nodeIndex: 0, width: width, textPool: pool)
        return (table, layout, extractFragments(table: table, layout: layout))
    }

    private func backgrounds(_ fragments: [Fragment]) -> [Fragment] {
        fragments.filter { if case .roundedBackground = $0.content { return true }; return false }
    }

    private func fixed(_ w: CGFloat, _ h: CGFloat) -> any RenderNode {
        AsyncImageNode(url: url, aspectRatio: 1).frame(width: w, height: h)
    }

    // MARK: - Background

    func testBackgroundIsPaintedBehindTheContentAtItsFrame() async throws {
        let node = VStackNode(spacing: 0) {
            AsyncImageNode(url: url, aspectRatio: 3)
            AsyncImageNode(url: url, aspectRatio: 1).background(blue, cornerRadius: 8)
        }
        let (_, _, fragments) = await layout(node)
        let bg = try XCTUnwrap(backgrounds(fragments).first)
        XCTAssertEqual(bg.frame, CGRect(x: 0, y: 100, width: 300, height: 300))
        let bgIndex = try XCTUnwrap(fragments.firstIndex { $0.id == bg.id })
        let imageIndex = try XCTUnwrap(fragments.lastIndex { if case .image = $0.content { return true }; return false })
        XCTAssertLessThan(bgIndex, imageIndex, "background is emitted first, so it sits behind")
    }

    func testPaddingBeforeBackgroundGrowsThePaintedBox() async throws {
        let (_, _, inside) = await layout(fixed(50, 20).padding(8).background(blue).frame(width: 300, alignment: .topLeading))
        XCTAssertEqual(backgrounds(inside).first?.frame, CGRect(x: 0, y: 0, width: 66, height: 36))

        let (_, _, outside) = await layout(fixed(50, 20).background(blue).padding(8).frame(width: 300, alignment: .topLeading))
        XCTAssertEqual(backgrounds(outside).first?.frame, CGRect(x: 8, y: 8, width: 50, height: 20))
    }

    func testBackgroundColourIsAppearanceOnly() {
        let a = fixed(50, 20).background(blue, cornerRadius: 4)
        let b = fixed(50, 20).background(red, cornerRadius: 9)
        XCTAssertEqual(a.layoutHash, b.layoutHash)
        XCTAssertNotEqual(a.appearanceHash, b.appearanceHash)
    }

    func testBackgroundBehindAStackPaintsItsPixels() async throws {
        let node = VStackNode(spacing: 0) { fixed(40, 40); fixed(40, 40) }
            .padding(10).background(blue, cornerRadius: 12)
        let (_, layout, fragments) = await layout(node, width: 120)
        XCTAssertEqual(layout.totalFrame.size, CGSize(width: 120, height: 100))
        let cell = RenderCell()
        cell.layer.frame = CGRect(origin: .zero, size: layout.totalFrame.size)
        cell.applyLayout(fragments)
        // Render the background's own layer: the cell's placeholder covers media until it loads.
        let bg = try XCTUnwrap(backgrounds(fragments).first)
        XCTAssertEqual(bg.frame, CGRect(x: 0, y: 0, width: 120, height: 100))
        let identity = try XCTUnwrap(cell.layerIdentityByFragmentID[bg.id])
        let bgLayer = try XCTUnwrap(cell.sublayers[identity])
        XCTAssertEqual(bgLayer.frame, bg.frame)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: bgLayer.bounds.size, format: format)
            .image { bgLayer.render(in: $0.cgContext) }
        let cg = try XCTUnwrap(image.cgImage)
        // Stretched across the whole box, not just the small template.
        let edge = try XCTUnwrap(pixel(cg, x: 3, y: 50))
        let farCorner = try XCTUnwrap(pixel(cg, x: 110, y: 90))
        XCTAssertEqual(farCorner.blue, 1, accuracy: 0.05)
        XCTAssertEqual(edge.alpha, 1, accuracy: 0.05)
        XCTAssertEqual(edge.blue, 1, accuracy: 0.05)
        XCTAssertEqual(edge.red, 0, accuracy: 0.05)
        // The very corner is cut by the 12pt rounding.
        XCTAssertLessThan(try XCTUnwrap(pixel(cg, x: 0, y: 0)).alpha, 0.5)
    }

    // MARK: - Overlay

    func testOverlayIsPlacedForEveryAlignment() async throws {
        let expected: [VAlignment: CGPoint] = [
            .topLeading: CGPoint(x: 0, y: 0), .top: CGPoint(x: 40, y: 0), .topTrailing: CGPoint(x: 80, y: 0),
            .leading: CGPoint(x: 0, y: 35), .center: CGPoint(x: 40, y: 35), .trailing: CGPoint(x: 80, y: 35),
            .bottomLeading: CGPoint(x: 0, y: 70), .bottom: CGPoint(x: 40, y: 70), .bottomTrailing: CGPoint(x: 80, y: 70),
        ]
        for (alignment, origin) in expected {
            let node = fixed(100, 80).overlay(alignment: alignment) { self.fixed(20, 10) }
            let (_, layout, fragments) = await layout(node)
            XCTAssertEqual(layout.totalFrame.size, CGSize(width: 100, height: 80), "overlay never resizes")
            let badge = try XCTUnwrap(fragments.last)
            XCTAssertEqual(badge.frame.origin, origin, "\(alignment)")
            XCTAssertEqual(badge.frame.size, CGSize(width: 20, height: 10))
        }
    }

    func testOverlayFollowsTheContentInsideAStack() async throws {
        let node = VStackNode(spacing: 4) {
            fixed(300, 50)
            fixed(300, 100).overlay(alignment: .topTrailing) { self.fixed(30, 12).padding(6) }
        }
        let (_, _, fragments) = await layout(node)
        let badge = try XCTUnwrap(fragments.last)
        XCTAssertEqual(badge.frame, CGRect(x: 300 - 6 - 30, y: 54 + 6, width: 30, height: 12))
    }

    func testOverlayLargerThanContentOverhangsEvenly() async throws {
        let (_, layout, fragments) = await layout(fixed(40, 40).overlay { self.fixed(60, 60) })
        XCTAssertEqual(layout.totalFrame.size, CGSize(width: 40, height: 40))
        XCTAssertEqual(fragments.last?.frame.origin, CGPoint(x: -10, y: -10))
    }

    func testOverlayAlignmentIsLayout() {
        let a = fixed(40, 40).overlay(alignment: .topLeading) { self.fixed(10, 10) }
        let b = fixed(40, 40).overlay(alignment: .bottomTrailing) { self.fixed(10, 10) }
        XCTAssertNotEqual(a.layoutHash, b.layoutHash)
    }

    func testDecoratedRowIsAContainerNotABlock() {
        let table = flatten(fixed(40, 40).background(blue), itemID: "row")
        guard case .decorated = table.nodes[0] else { return XCTFail("expected a decorated row") }
        XCTAssertFalse(table.isBlockLeaf(at: 0))
        XCTAssertTrue(table.isBlockLeaf(at: 1))
    }

    // MARK: - Helpers

    private struct RGBA { let red: CGFloat; let green: CGFloat; let blue: CGFloat; let alpha: CGFloat }

    private func pixel(_ image: CGImage, x: Int, y: Int) -> RGBA? {
        guard x >= 0, y >= 0, x < image.width, y < image.height else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        let a = CGFloat(bytes[3]) / 255
        guard a > 0 else { return RGBA(red: 0, green: 0, blue: 0, alpha: 0) }
        return RGBA(red: CGFloat(bytes[0]) / 255 / a, green: CGFloat(bytes[1]) / 255 / a,
                    blue: CGFloat(bytes[2]) / 255 / a, alpha: a)
    }
}
#endif
