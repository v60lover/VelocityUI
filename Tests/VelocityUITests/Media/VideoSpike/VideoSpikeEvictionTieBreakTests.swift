// VideoSpikeEvictionTieBreakTests.swift

import XCTest
@_spi(Diagnostics) @testable import VelocityUI

/// Candidate for the pool's eviction order: lowest visibility first, then oldest attach, then BlockKey.
private struct SpikeSlot {
    let key: BlockKey
    let visibility: Double
    let attachOrder: Int
}

/// BlockKey is Hashable only; the spike orders it by (index, itemID description). The real pool
/// needs a stable total order on BlockKey for this tie-break.
private func keyLess(_ a: BlockKey, _ b: BlockKey) -> Bool {
    if a.index != b.index { return a.index < b.index }
    return "\(a.itemID)" < "\(b.itemID)"
}

private func evictionVictim(_ slots: [SpikeSlot]) -> SpikeSlot? {
    slots.min { a, b in
        if a.visibility != b.visibility { return a.visibility < b.visibility }
        if a.attachOrder != b.attachOrder { return a.attachOrder < b.attachOrder }
        return keyLess(a.key, b.key)
    }
}

/// Spike VelocityUI-ns55.1 Q6.
final class VideoSpikeEvictionTieBreakTests: XCTestCase {
    private func key(_ i: Int) -> BlockKey { BlockKey(itemID: "item", index: i) }

    func testLowerVisibilityEvictedFirst() {
        let slots = [SpikeSlot(key: key(1), visibility: 0.8, attachOrder: 1),
                     SpikeSlot(key: key(2), visibility: 0.3, attachOrder: 5),
                     SpikeSlot(key: key(3), visibility: 0.5, attachOrder: 0)]
        XCTAssertEqual(evictionVictim(slots)?.key, key(2))
    }

    func testEqualVisibilityEvictsOlderAttach() {
        let slots = [SpikeSlot(key: key(1), visibility: 0.5, attachOrder: 7),
                     SpikeSlot(key: key(2), visibility: 0.5, attachOrder: 3),
                     SpikeSlot(key: key(3), visibility: 0.5, attachOrder: 9)]
        XCTAssertEqual(evictionVictim(slots)?.key, key(2))
    }

    func testFullTieFallsToBlockKeyOrder() {
        let slots = [SpikeSlot(key: key(9), visibility: 0.5, attachOrder: 2),
                     SpikeSlot(key: key(4), visibility: 0.5, attachOrder: 2),
                     SpikeSlot(key: key(6), visibility: 0.5, attachOrder: 2)]
        XCTAssertEqual(evictionVictim(slots)?.key, key(4))
    }

    func testResultIndependentOfInputOrder() {
        var slots: [SpikeSlot] = (0..<8).map {
            SpikeSlot(key: key($0), visibility: Double($0 % 3) / 10, attachOrder: $0 % 2)
        }
        let expected = evictionVictim(slots)?.key
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<50 {
            slots.shuffle(using: &rng)
            XCTAssertEqual(evictionVictim(slots)?.key, expected)
        }
    }
}
