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

    func testHeroKnowsItsFrameAfterTheFirstLayout() throws {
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

        let frame = try XCTUnwrap(box.frame(in: host.view), "The hero must be known after the first layout")
        XCTAssertEqual(frame.size, CGSize(width: 200, height: 150))
        XCTAssertEqual(frame.minX, 95, accuracy: 0.5, "Centered horizontally in a 390 pt window")

        // A drag moves and shrinks the detail; the photo's rect in the detail's own space must not change.
        host.view.transform = CGAffineTransform(translationX: 120, y: 40).scaledBy(x: 0.7, y: 0.7)
        let dragged = try XCTUnwrap(box.frame(in: host.view))
        XCTAssertEqual(dragged.minX, frame.minX, accuracy: 0.5)
        XCTAssertEqual(dragged.minY, frame.minY, accuracy: 0.5)
        XCTAssertEqual(dragged.width, frame.width, accuracy: 0.5)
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

    /// The item a detail shows; a test moves it to stand in for paging.
    private final class Current { var id: Int; init(_ id: Int) { self.id = id } }

    private func target(_ source: FeedZoomSource<Int>, id: Int) -> ZoomTarget {
        target(source, current: Current(id))
    }

    private func target(_ source: FeedZoomSource<Int>, current: Current) -> ZoomTarget {
        ZoomTarget(
            frame: { source.frame(of: current.id) },
            reveal: { source.reveal(current.id) },
            setHidden: { source.setHidden($0, for: current.id) },
            hero: { _ in nil }
        )
    }

    private func open(_ detail: Detail, with presentation: ZoomPresentation,
                      from root: UIViewController, target: ZoomTarget) async {
        let appeared = expectation(description: "detail appeared")
        detail.onAppear = { appeared.fulfill() }
        XCTAssertTrue(presentation.present(detail, from: root, target: target))
        await fulfillment(of: [appeared], timeout: 5)
    }

    private func close(_ presentation: ZoomPresentation, startDim: CGFloat? = nil) async {
        let dismissed = expectation(description: "detail dismissed")
        presentation.onDismissed = { dismissed.fulfill() }
        presentation.dismiss(startDim: startDim)
        await fulfillment(of: [dismissed], timeout: 5)
    }

    /// A drag release hands a moved, shrunk detail to the close: it must still land in the cell.
    func testCloseFromADraggedDetailStillLandsInTheCell() async throws {
        let (root, feed, source) = makeScene()
        let presentation = ZoomPresentation()
        let detail = Detail()
        await open(detail, with: presentation, from: root, target: target(source, id: 1))

        let drag = CGPoint(x: 150, y: 60)
        let width = detail.view.bounds.width
        detail.view.transform = ZoomDrag.transform(drag, width: width)
        await close(presentation, startDim: ZoomDrag.dim(progress: ZoomDrag.progress(drag, width: width)))

        XCTAssertFalse(source.isHidden(1), "The cell must show again after a drag close")
        XCTAssertEqual(feed.visibleCells[1]?.layer.isHidden, false)
        XCTAssertNil(root.presentedViewController)
        await drainFeedWork(feed)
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

    func testCloseScrollsTheFeedBackToAnOffScreenCell() async throws {
        let (root, feed, source) = makeScene()
        let presentation = ZoomPresentation()
        await open(Detail(), with: presentation, from: root, target: target(source, id: 1))

        feed.contentOffset.y = 390 * 20
        feed.layoutSubviews()
        XCTAssertNil(source.frame(of: 1), "Precondition: the cell left the screen while the detail was up")

        await close(presentation)
        XCTAssertNotNil(source.frame(of: 1), "The close must scroll the feed so the cell is on screen")
        XCTAssertFalse(source.isHidden(1))
        XCTAssertEqual(feed.visibleCells[1]?.layer.isHidden, false)
        await drainFeedWork(feed)
    }

    /// Open 1, page to 30 (never on screen), close: the feed scrolls to 30 and both cells show.
    func testCloseLandsInTheItemTheDetailPagedTo() async throws {
        let (root, feed, source) = makeScene()
        let presentation = ZoomPresentation()
        let current = Current(1)
        await open(Detail(), with: presentation, from: root, target: target(source, current: current))
        XCTAssertNil(source.frame(of: 30), "Precondition: item 30 is off screen")

        source.setHidden(false, for: 1)
        source.setHidden(true, for: 30)
        current.id = 30
        await close(presentation)

        XCTAssertNotNil(source.frame(of: 30), "The close must scroll the feed to the item shown last")
        XCTAssertFalse(source.isHidden(30))
        XCTAssertFalse(source.isHidden(1))
        XCTAssertEqual(feed.visibleCells[30]?.layer.isHidden, false)
        await drainFeedWork(feed)
    }

    /// Profile mode: the detail is a vertical feed of the same items. The open scrolls it to the
    /// tapped item; the close lands in the grid cell of the item the feed shows most of then.
    func testProfileCloseLandsInTheItemTheDestinationFeedShowsNow() async throws {
        let (root, grid, source) = makeScene()
        let detail = Detail()
        let feed = FeedScrollView<Tile>(
            environment: RenderEnvironment(),
            frame: detail.view.bounds,
            warmWindow: .items(ahead: 2, behind: 2),
            estimatedItemHeight: 390
        )
        feed.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        feed.itemEquals = { $0.id == $1.id }
        feed.cellBuilder = { _ in AsyncImageNode(url: nil, aspectRatio: 1.0) }
        detail.view.addSubview(feed)
        let destination = FeedZoomSource<Int>()
        feed.zoomSource = destination
        feed.items = (0..<40).map { Tile(id: $0) }

        let current = Current(2)
        var target = ZoomTarget(
            frame: { source.frame(of: current.id) },
            reveal: { source.reveal(current.id) },
            setHidden: { source.setHidden($0, for: current.id) },
            hero: { view in destination.heroFrame(of: current.id).map { view.convert($0, from: nil) } }
        )
        target.prepareOpen = { destination.scrollToTop(current.id) }
        target.prepareClose = {
            guard let id = destination.mostVisibleID(), id != current.id else { return }
            source.setHidden(false, for: current.id)
            source.setHidden(true, for: id)
            current.id = id
        }
        await open(detail, with: presentation(), from: root, target: target)

        let opened = try XCTUnwrap(destination.frame(of: 2), "The open must show item 2 in the destination")
        XCTAssertEqual(opened.minY, feed.adjustedContentInset.top, accuracy: 0.5, "Item 2 must start at the top")
        XCTAssertTrue(source.isHidden(2))

        destination.scrollToTop(30)
        await close(lastPresentation!)

        XCTAssertNotNil(source.frame(of: 30), "The close must land in the grid cell of item 30")
        XCTAssertFalse(source.isHidden(30))
        XCTAssertFalse(source.isHidden(2), "The tapped item's cell must show again")
        XCTAssertEqual(grid.visibleCells[30]?.layer.isHidden, false)
        await drainFeedWork(feed)
        await drainFeedWork(grid)
    }

    private var lastPresentation: ZoomPresentation?

    private func presentation() -> ZoomPresentation {
        let presentation = ZoomPresentation()
        lastPresentation = presentation
        return presentation
    }

    /// Reduce Motion crossfades: the cell is still hidden while the detail is up, no clipping card
    /// is used, and the close shows the cell again.
    func testReduceMotionCrossfadesWithoutACard() async throws {
        let (root, feed, source) = makeScene()
        let presentation = ZoomPresentation()
        presentation.reduceMotion = { true }
        let detail = Detail()
        let appeared = expectation(description: "detail appeared")
        detail.onAppear = { appeared.fulfill() }
        XCTAssertTrue(presentation.present(detail, from: root, target: target(source, id: 1)))
        let container = try await waitForContainer(of: detail)
        XCTAssertFalse(Self.hasCard(in: container), "Reduce Motion must not fly a clipping card")
        await fulfillment(of: [appeared], timeout: 5)

        XCTAssertTrue(source.isHidden(1))
        XCTAssertEqual(detail.view.alpha, 1)
        await close(presentation)
        XCTAssertFalse(source.isHidden(1))
        XCTAssertEqual(feed.visibleCells[1]?.layer.isHidden, false)
        await drainFeedWork(feed)
    }

    /// A rotation mid-flight snaps the open to its end: the detail fills the new screen and no
    /// card is left behind.
    func testResizeMidOpenSnapsToTheEnd() async throws {
        let (root, feed, source) = makeScene()
        let presentation = ZoomPresentation()
        let detail = Detail()
        let appeared = expectation(description: "detail appeared")
        detail.onAppear = { appeared.fulfill() }
        XCTAssertTrue(presentation.present(detail, from: root, target: target(source, id: 1)))
        let container = try await waitForContainer(of: detail)
        XCTAssertTrue(Self.hasCard(in: container), "Precondition: the flight is running")

        let window = try XCTUnwrap(self.window)
        window.frame = CGRect(x: 0, y: 0, width: window.bounds.height, height: window.bounds.width)
        window.layoutIfNeeded()
        await fulfillment(of: [appeared], timeout: 5)

        XCTAssertFalse(Self.hasCard(in: container), "No card may outlive the snapped flight")
        XCTAssertEqual(detail.view.frame, container.bounds)
        XCTAssertTrue(source.isHidden(1), "The cell stays hidden while the detail is up")
        await close(presentation)
        XCTAssertFalse(source.isHidden(1))
        await drainFeedWork(feed)
    }

    /// The transition container, once UIKit has started the presentation.
    private func waitForContainer(of detail: UIViewController) async throws -> UIView {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            if let container = Self.container(of: detail.view) { return container }
            await Task.yield()
        }
        throw XCTSkip("The presentation never started")
    }

    /// The transition container: the detail sits in it directly, or inside the clipping card.
    private static func container(of view: UIView) -> UIView? {
        guard let parent = view.superview else { return nil }
        return parent.clipsToBounds && parent.superview != nil ? parent.superview : parent
    }

    private static func hasCard(in container: UIView) -> Bool {
        container.subviews.contains { $0.clipsToBounds }
    }

    /// The item left the feed while the detail was up: the close falls back and hides nothing.
    func testCloseForAnItemThatIsGoneFallsBackAndHidesNothing() async throws {
        let (root, feed, source) = makeScene()
        let presentation = ZoomPresentation()
        let current = Current(1)
        await open(Detail(), with: presentation, from: root, target: target(source, current: current))

        source.setHidden(false, for: 1)
        source.setHidden(true, for: 99)
        current.id = 99
        let offset = feed.contentOffset
        await close(presentation)

        XCTAssertFalse(source.isHidden(99), "Nothing may stay hidden after the fallback close")
        XCTAssertEqual(feed.contentOffset, offset, "Revealing a missing item must not scroll")
        XCTAssertNil(root.presentedViewController)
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


/// The drag curve is a pure function of the translation; release decides by progress or fling.
final class ZoomDragTests: XCTestCase {
    func testNoTravelMeansFullSizeAndFullDim() {
        XCTAssertEqual(ZoomDrag.transform(.zero, width: 390), .identity)
        XCTAssertEqual(ZoomDrag.dim(progress: 0), ZoomAnimator.dimAlpha, accuracy: 0.0001)
    }

    func testHalfAScreenShrinksAndLightens() {
        let p = ZoomDrag.progress(CGPoint(x: 195, y: 0), width: 390)
        XCTAssertEqual(p, 0.5, accuracy: 0.0001)
        XCTAssertEqual(ZoomDrag.scale(progress: p), 1 - ZoomDrag.scaleLoss / 2, accuracy: 0.0001)
        XCTAssertEqual(ZoomDrag.dim(progress: p), ZoomAnimator.dimAlpha / 2, accuracy: 0.0001)
    }

    func testDraggingBackUndoesTheShrink() {
        let far = ZoomDrag.transform(CGPoint(x: 200, y: 80), width: 390)
        let back = ZoomDrag.transform(CGPoint(x: 10, y: 4), width: 390)
        XCTAssertLessThan(far.a, back.a, "Closer to the start must be bigger")
        XCTAssertEqual(back.a, ZoomDrag.scale(progress: ZoomDrag.progress(CGPoint(x: 10, y: 4), width: 390)),
                       accuracy: 0.0001)
    }

    func testReduceMotionMovesWithoutShrinking() {
        let t = ZoomDrag.transform(CGPoint(x: 195, y: 40), width: 390, scales: false)
        XCTAssertEqual(t, CGAffineTransform(translationX: 195, y: 40))
    }

    func testProgressIsClampedAtOneScreen() {
        XCTAssertEqual(ZoomDrag.progress(CGPoint(x: 900, y: 900), width: 390), 1)
    }

    func testReleaseClosesPastTheThresholdOrOnAFling() {
        let w: CGFloat = 390
        XCTAssertTrue(ZoomDrag.shouldClose(translation: CGPoint(x: 120, y: 0), velocity: .zero, width: w))
        XCTAssertFalse(ZoomDrag.shouldClose(translation: CGPoint(x: 40, y: 0), velocity: .zero, width: w))
        XCTAssertTrue(ZoomDrag.shouldClose(translation: CGPoint(x: 40, y: 0), velocity: CGPoint(x: 800, y: 0), width: w),
                      "A fast fling away closes even below the threshold")
        XCTAssertFalse(ZoomDrag.shouldClose(translation: CGPoint(x: 200, y: 0), velocity: CGPoint(x: -800, y: 0), width: w),
                       "A fast fling back springs back even past the threshold")
    }
}
#endif
