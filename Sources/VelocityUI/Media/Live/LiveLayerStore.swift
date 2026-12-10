// LiveLayerStore.swift

import Foundation

/// Playback memory of live layers, keyed by `BlockKey`. Outlives cell recycle and unmount, so an
/// item that scrolls away and back neither replays a finished `.once` nor restarts a `.loop`.
///
/// Bounded: past `capacity` the least recently used records go. Losing one is safe; the item
/// then counts as first seen again (it rests on its poster, it does not replay).
@MainActor
final class LiveLayerStore {
    private struct Record {
        var trigger: Int?
        var loopStart: TimeInterval?
        var lastUse: UInt64
    }

    nonisolated let capacity: Int
    private var records: [BlockKey: Record] = [:]
    private var clock: UInt64 = 0

    nonisolated init(capacity: Int = 2000) {
        self.capacity = max(1, capacity)
    }

    var count: Int { records.count }

    /// Whether a `.once` layer should play now. First sight only records `trigger` as the baseline,
    /// otherwise every item would play on its first appearance; afterwards a changed trigger plays.
    func shouldPlayOnce(_ key: BlockKey, trigger: Int) -> Bool {
        var record = touch(key)
        defer { records[key] = record; evictIfNeeded() }
        guard let seen = record.trigger else {
            record.trigger = trigger
            return false
        }
        guard seen != trigger else { return false }
        record.trigger = trigger
        return true
    }

    /// Where a `.loop` layer is in its cycle at `now`, in seconds within `0..<duration`. The first
    /// call starts the clock; later calls continue it as if the layer never stopped.
    func loopPhase(_ key: BlockKey, duration: TimeInterval, now: TimeInterval) -> TimeInterval {
        var record = touch(key)
        defer { records[key] = record; evictIfNeeded() }
        guard let start = record.loopStart else {
            record.loopStart = now
            return 0
        }
        guard duration > 0 else { return 0 }
        let phase = (now - start).truncatingRemainder(dividingBy: duration)
        return phase < 0 ? phase + duration : phase
    }

    private func touch(_ key: BlockKey) -> Record {
        clock &+= 1
        var record = records[key] ?? Record(lastUse: clock)
        record.lastUse = clock
        return record
    }

    /// Drops the oldest quarter in one pass, so the sort runs once per `capacity / 4` inserts.
    private func evictIfNeeded() {
        guard records.count > capacity else { return }
        let target = capacity - capacity / 4
        let oldest = records.sorted { $0.value.lastUse < $1.value.lastUse }.prefix(records.count - target)
        for (key, _) in oldest { records[key] = nil }
    }
}
