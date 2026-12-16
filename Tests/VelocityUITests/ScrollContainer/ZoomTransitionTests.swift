// ZoomTransitionTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
import SwiftUI
@_spi(Diagnostics) @testable import VelocityUI

final class ZoomGeometryTests: XCTestCase {

    /// A square cell of a 4:3 landscape photo shows its center square; in the detail that square
    /// is the photo's full height, centered.
    func testInscribedSquareInALandscapePhotoIsItsCenteredFullHeight() {
        let photo = CGRect(x: 0, y: 200, width: 400, height: 300)
        XCTAssertEqual(ZoomGeometry.inscribed(aspect: 1, in: photo), CGRect(x: 50, y: 200, width: 300, height: 300))
    }

    /// At the cell end the card must show exactly the cell's crop: the crop rect of the photo maps
    /// onto the card bounds.
    func testPlacementMapsThePhotosCellCropOntoTheCard() {
        let view = CGSize(width: 390, height: 844)
        let photo = CGRect(x: 0, y: 200, width: 390, height: 292.5)
        let card = CGSize(width: 130, height: 130)
        let (center, scale) = ZoomGeometry.placement(photo: photo, cardSize: card, viewSize: view)
        let crop = ZoomGeometry.inscribed(aspect: 1, in: photo)
        func map(_ p: CGPoint) -> CGPoint {
            CGPoint(x: center.x + scale * (p.x - view.width / 2), y: center.y + scale * (p.y - view.height / 2))
        }
        let topLeft = map(CGPoint(x: crop.minX, y: crop.minY))
        let bottomRight = map(CGPoint(x: crop.maxX, y: crop.maxY))
        XCTAssertEqual(topLeft.x, 0, accuracy: 0.001)
        XCTAssertEqual(topLeft.y, 0, accuracy: 0.001)
        XCTAssertEqual(bottomRight.x, card.width, accuracy: 0.001)
        XCTAssertEqual(bottomRight.y, card.height, accuracy: 0.001)
    }

    func testInscribedSquareInAPortraitPhotoIsItsCenteredFullWidth() {
        let photo = CGRect(x: 0, y: 100, width: 300, height: 600)
        XCTAssertEqual(ZoomGeometry.inscribed(aspect: 1, in: photo), CGRect(x: 0, y: 250, width: 300, height: 300))
    }

    func testCenterCropKeepsTheMiddleAtTheRequestedAspect() throws {
        let wide = try XCTUnwrap(Self.image(width: 200, height: 100))
        let square = ZoomGeometry.centerCrop(wide, toAspect: 1)
        XCTAssertEqual(square.width, 100)
        XCTAssertEqual(square.height, 100)

        let tall = try XCTUnwrap(Self.image(width: 100, height: 300))
        let half = ZoomGeometry.centerCrop(tall, toAspect: 0.5)
        XCTAssertEqual(half.width, 100)
        XCTAssertEqual(half.height, 200)
    }

    private static func image(width: Int, height: Int) -> CGImage? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?
            .makeImage()
    }
}

/// The detail marks its photo with `zoomHero()`; the presentation reads the frame from the box.
@MainActor
final class ZoomHeroTests: XCTestCase {

    func testHeroReportsItsWindowFrameOnFirstLayout() throws {
        let box = ZoomHeroBox()
        let root = VStack(spacing: 0) {
            Color.red.frame(height: 100)
            Color.blue.frame(width: 200, height: 150).zoomHero()
            Spacer()
        }
        .environment(\.zoomHeroBox, box)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let host = UIHostingController(rootView: root)
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()

        let frame = try XCTUnwrap(box.frame, "The hero must report during the first layout pass")
        XCTAssertEqual(frame.size, CGSize(width: 200, height: 150))
        XCTAssertEqual(frame.minX, 95, accuracy: 0.5, "Centered horizontally in a 390 pt window")
        window.isHidden = true
    }

    func testHeroOutsideAZoomDetailDoesNothing() {
        let host = UIHostingController(rootView: Color.blue.frame(width: 10, height: 10).zoomHero())
        host.view.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        host.view.layoutIfNeeded()
    }
}

/// Opens and closes a real detail controller over a real feed in an on-screen window.
@MainActor
final class ZoomPresentationTests: XCTestCase {
    private struct Tile: Identifiable, Sendable { let id: Int }

    private final class Detail: UIViewController {
        var onAppear: (() -> Void)?
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            onAppear?()
        }
    }

    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    private func makeScene() -> (UIViewController, FeedScrollView<Tile>, FeedZoomSource<Int>) {
        let window = makeSceneWindow(frame: UIScreen.main.bounds)
        let root = UIViewController()
        window.rootViewController = root
        self.window = window
        let feed = FeedScrollView<Tile>(
            environment: RenderEnvironment(),
            frame: root.view.bounds,
            warmWindow: .items(ahead: 2, behind: 2),
            estimatedItemHeight: 390
        )
        feed.itemEquals = { $0.id == $1.id }
        feed.cellBuilder = { _ in AsyncImageNode(url: nil, aspectRatio: 1.0) }
        root.view.addSubview(feed)
        let source = FeedZoomSource<Int>()
        feed.zoomSource = source
        feed.items = (0..<40).map { Tile(id: $0) }
        feed.layoutSubviews()
        return (root, feed, source)
    }

    private func target(_ source: FeedZoomSource<Int>, id: Int) -> ZoomTarget {
        ZoomTarget(
            frame: { source.frame(of: id) },
            snapshot: { source.snapshot(of: id) },
            setHidden: { source.setHidden($0, for: id) },
            hero: { nil }
        )
    }

    private func open(_ detail: Detail, with presentation: ZoomPresentation,
                      from root: UIViewController, target: ZoomTarget) async {
        let appeared = expectation(description: "detail appeared")
        detail.onAppear = { appeared.fulfill() }
        XCTAssertTrue(presentation.present(detail, from: root, target: target))
        await fulfillment(of: [appeared], timeout: 5)
    }

    private func close(_ presentation: ZoomPresentation) async {
        let dismissed = expectation(description: "detail dismissed")
        presentation.onDismissed = { dismissed.fulfill() }
        presentation.dismiss()
        await fulfillment(of: [dismissed], timeout: 5)
    }

    func testOpenHidesTheCellAndCloseShowsItAgain() async throws {
        let (root, feed, source) = makeScene()
        XCTAssertNotNil(source.frame(of: 1), "Precondition: cell 1 is on screen")
        let presentation = ZoomPresentation()
        let detail = Detail()

        await open(detail, with: presentation, from: root, target: target(source, id: 1))
        XCTAssertTrue(source.isHidden(1), "The cell must stay hidden while the detail is up")
        XCTAssertEqual(feed.visibleCells[1]?.layer.isHidden, true)
        XCTAssertEqual(detail.view.transform, .identity, "The detail must end the open at full size")

        await close(presentation)
        XCTAssertFalse(source.isHidden(1), "The cell must show again once the close lands")
        XCTAssertEqual(feed.visibleCells[1]?.layer.isHidden, false)
        XCTAssertFalse(presentation.isPresenting)
        XCTAssertNil(root.presentedViewController)
        await drainFeedWork(feed)
    }

    func testCloseWithTheCellOffScreenStillShowsItAgain() async throws {
        let (root, feed, source) = makeScene()
        let presentation = ZoomPresentation()
        await open(Detail(), with: presentation, from: root, target: target(source, id: 1))

        feed.contentOffset.y = 390 * 20
        feed.layoutSubviews()
        XCTAssertNil(source.frame(of: 1), "Precondition: the cell left the screen while the detail was up")

        await close(presentation)
        XCTAssertFalse(source.isHidden(1), "The fallback close must still unhide the item")
        feed.contentOffset.y = 0
        feed.layoutSubviews()
        XCTAssertEqual(feed.visibleCells[1]?.layer.isHidden, false)
        await drainFeedWork(feed)
    }

    func testPresentIsRefusedWhileThePresenterIsOffWindow() {
        let source = FeedZoomSource<Int>()
        let presentation = ZoomPresentation()
        XCTAssertFalse(presentation.present(Detail(), from: UIViewController(), target: target(source, id: 1)))
        XCTAssertFalse(presentation.isPresenting)
        XCTAssertFalse(source.isHidden(1), "A refused present must not hide the cell")
    }
}
#endif
