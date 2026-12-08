// GIFActor+TestHooks.swift

#if canImport(UIKit)
import CoreGraphics
import Foundation

/// Test-only state `GIFActor` holds by reference (extensions cannot add stored properties).
/// Touched only from the actor's own isolated methods. Always compiled: production code reads it.
final class GIFActorTestHooks {
    /// When set, every decode suspends here while holding its decode slot.
    var decodeBodyGate: (@Sendable () async -> Void)?
    /// Network/file loads started (coalesced joins do not count).
    var fetchCount = 0
}

#if canImport(XCTest)
extension GIFActor {
    func _testSetDecodeBodyGate(_ gate: (@Sendable () async -> Void)?) { _testHooks.decodeBodyGate = gate }
    func _testFetchCount() -> Int { _testHooks.fetchCount }
    func _testResidentIndices(for key: BlockKey) -> [Int] { players[key].map { $0.frames.keys.sorted() } ?? [] }
    func _testResidentBytes() -> Int { residentBytes }
    func _testFrameBytes(for key: BlockKey) -> Int? { players[key]?.frameBytes }
    func _testHasBytes(for url: URL) -> Bool { bytes[url] != nil }
    func _testDecodeWaiterCount(priority: DecodePriority) async -> Int {
        await decodeSemaphore._waiterCount(priority: priority)
    }
}
#endif
#endif
