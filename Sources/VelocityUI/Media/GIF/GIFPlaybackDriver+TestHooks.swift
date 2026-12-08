// GIFPlaybackDriver+TestHooks.swift

#if canImport(UIKit) && canImport(XCTest)
import Foundation

extension GIFPlaybackDriver {
    /// Awaits every task the driver started, including ones started while waiting.
    func _testSettle() async {
        while let task = inFlight.values.first {
            await task.value
            // A cancelled task may not have run its cleanup yet; never spin on it.
            if let id = inFlight.first(where: { $0.value == task })?.key { inFlight[id] = nil }
        }
    }

    func _testShownIndex(_ key: BlockKey) -> Int? { entries[key]?.shownIndex }
    func _testIsPlaying(_ key: BlockKey) -> Bool { entries[key].map(isPlaying) ?? false }
    func _testMainFrameCount(_ key: BlockKey) -> Int { entries[key]?.frames.count ?? 0 }
    /// Whether any GIF wants ticks (the link runs exactly when this is true).
    func _testWantsTicks() -> Bool { entries.values.contains(where: isPlaying) }
    func _testLink() -> CommitLink? { link }
}
#endif
