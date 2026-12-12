// RenderCellLiveTests.swift

#if canImport(UIKit)
import XCTest
import UIKit
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class RenderCellLiveTests: XCTestCase {
    private let probe = PosterProbe()
    private let key = BlockKey(itemID: "post", index: 0)

    private func fragment(trigger: Int, playback: LivePlayback = .once) -> Fragment {
        let d = LiveLayerNode(ProbeContent(probe: probe), size: CGSize(width: 40, height: 40),
                              playback: playback, trigger: trigger).descriptor
        return Fragment(id: 3, content: .live(d), frame: CGRect(x: 10, y: 10, width: 40, height: 40))
    }

    private func makeController() -> LiveLayerController {
        LiveLayerController(maxLive: 6, store: LiveLayerStore(), now: { 0 }, usesDisplayLink: false)
    }

    private func makeCell(_ controller: LiveLayerController) -> RenderCell {
        let cell = RenderCell()
        cell.layer.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        cell.liveLayers = controller
        return cell
    }

    /// Mount + visibility, as the scroll container reports them, then the cell's registration.
    private func show(_ cell: RenderCell, _ controller: LiveLayerController) {
        controller.mediaDidMount(key, kind: .live)
        controller.mediaVisibilityDidChange(key, bucket: 10)
        cell.syncLiveRegistration(nodeIndex: 3, key: key, descriptor: nil, scale: 2)
    }

    /// Waits for the poster draw the cell started; requests for one key are delivered in order.
    private func settlePoster(_ cell: RenderCell, _ controller: LiveLayerController) async throws {
        let host = try XCTUnwrap(cell.liveHosts[3])
        let posterKey = try XCTUnwrap(host.posterKey)
        let done = expectation(description: "poster")
        controller.posters.request(posterKey, descriptor: host.descriptor, scale: 2) { _ in done.fulfill() }
        await fulfillment(of: [done], timeout: 5)
    }

    func testLiveFragmentGetsAHostInsideItsSublayerWithAPoster() async throws {
        let controller = makeController()
        let cell = makeCell(controller)
        cell.applyLayout([fragment(trigger: 0)])
        let host = try XCTUnwrap(cell.liveHosts[3])
        let identity = try XCTUnwrap(cell.layerIdentityByFragmentID[3])
        XCTAssertTrue(host.container === cell.sublayers[identity])
        show(cell, controller)
        try await settlePoster(cell, controller)
        XCTAssertTrue(host.hasPoster)
        XCTAssertTrue(controller.isRegistered(key, host: host))
    }

    func testTriggerChangeOnTheSameCellPlaysUnderThePoster() throws {
        let controller = makeController()
        let cell = makeCell(controller)
        cell.applyLayout([fragment(trigger: 0)])
        show(cell, controller)
        controller.commit()
        let host = try XCTUnwrap(cell.liveHosts[3])
        XCTAssertFalse(host.showsLiveLayer, "first sight rests on the poster")

        cell.applyLayout([fragment(trigger: 1)])
        cell.syncLiveRegistration(nodeIndex: 3, key: key, descriptor: nil, scale: 2)
        controller.commit()
        XCTAssertTrue(host.showsLiveLayer)
        XCTAssertTrue(host.posterLayer.isHidden)
        let live = try XCTUnwrap(host.liveLayer)
        XCTAssertTrue(live.superlayer === host.container)
        XCTAssertLessThan(
            try XCTUnwrap(host.container.sublayers?.firstIndex { $0 === live }),
            try XCTUnwrap(host.container.sublayers?.firstIndex { $0 === host.posterLayer }),
            "the live layer sits under the poster")
    }

    func testRecycleForAnotherItemStopsTheAnimationAndClearsThePoster() async throws {
        let controller = makeController()
        let cell = makeCell(controller)
        cell.applyLayout([fragment(trigger: 0, playback: .loop)])
        show(cell, controller)
        try await settlePoster(cell, controller)
        controller.commit()
        let host = try XCTUnwrap(cell.liveHosts[3])
        XCTAssertTrue(host.showsLiveLayer)

        cell.prepareForReuse(for: AnyHashable("other"))
        XCTAssertFalse(host.showsLiveLayer, "the old item's animation must not show in the new item")
        XCTAssertFalse(host.hasPoster, "nor its poster")
        XCTAssertFalse(controller.isRegistered(key, host: host))
    }

    /// Device bug: like, scroll away, scroll back. The cell got a `LayoutCache` hit measured before
    /// the like (trigger 0), registered it, and the store saw 1 -> 0 as a new tap and replayed.
    func testStaleFragmentsFromLayoutCacheDoNotReplayAfterScrollBack() throws {
        let controller = makeController()
        let cell = makeCell(controller)
        cell.applyLayout([fragment(trigger: 0)])
        show(cell, controller)
        controller.commit()
        let liked = fragment(trigger: 1)
        guard case .live(let current) = liked.content else { return XCTFail("expected a live fragment") }
        cell.applyLayout([liked])
        cell.syncLiveRegistration(nodeIndex: 3, key: key, descriptor: current, scale: 2)
        controller.commit()
        XCTAssertEqual(controller._mountCount, 1, "the like plays")

        // Scrolled away: the cell goes back to the pool, the tracker unmounts the key.
        cell.prepareForReuse(for: AnyHashable("other"))
        controller.mediaDidUnmount(key)
        // Scrolled back: stale fragments (trigger 0) from the layout cache, current table says 1.
        cell.prepareForReuse(for: AnyHashable("post"))
        cell.applyLayout([fragment(trigger: 0)])
        controller.mediaDidMount(key, kind: .live)
        controller.mediaVisibilityDidChange(key, bucket: 10)
        cell.syncLiveRegistration(nodeIndex: 3, key: key, descriptor: current, scale: 2)
        controller.commit()
        XCTAssertEqual(controller._mountCount, 1, "returning to a liked post must not replay")
        XCTAssertEqual(cell.liveHosts[3]?.descriptor.trigger, 1, "the slot shows the current state")
    }

    func testDroppingTheFragmentRemovesTheHost() {
        let controller = makeController()
        let cell = makeCell(controller)
        cell.applyLayout([fragment(trigger: 0)])
        show(cell, controller)
        cell.applyLayout([])
        XCTAssertTrue(cell.liveHosts.isEmpty)
        XCTAssertTrue(controller._liveKeys.isEmpty)
    }
}
#endif
