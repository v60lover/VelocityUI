// VideoController+TestHooks.swift

#if canImport(UIKit)
import AVFoundation

#if canImport(XCTest)
extension VideoController {
    /// Test-only: waits for every in-flight asset fetch, so tests need no sleeps.
    func _settleFetches() async {
        for entry in Array(entries.values) { await entry.fetch?.value }
    }

    func _player(for key: BlockKey) -> AVPlayer? { entries[key]?.slot?.player }
    func _isAttached(_ key: BlockKey) -> Bool { entries[key]?.slot != nil }
    func _isPlaying(_ key: BlockKey) -> Bool { entries[key]?.isPlaying ?? false }
    var _attachedKeys: Set<BlockKey> { Set(entries.values.filter { $0.slot != nil }.map(\.key)) }
    var _poolSize: Int { slots.count }
    func _hasFailed(_ key: BlockKey) -> Bool { entries[key]?.failed ?? false }
    func _descriptorMuted(_ key: BlockKey) -> Bool? { entries[key]?.descriptor?.muted }
    func _isRegistered(_ key: BlockKey) -> Bool { entries[key]?.host != nil }
    var _registeredKeys: Set<BlockKey> { Set(entries.values.filter { $0.host != nil }.map(\.key)) }
    var _hasEntries: Bool { !entries.isEmpty }
    func _failCurrentItem(for key: BlockKey) {
        guard let slot = entries[key]?.slot, let item = slot.player.currentItem else { return }
        itemDidFail(on: slot, itemID: ObjectIdentifier(item))
    }
}
#endif
#endif
