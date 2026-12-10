// LiveLayerController+TestHooks.swift

#if canImport(UIKit)
import QuartzCore

#if canImport(XCTest)
extension LiveLayerController {
    var _liveKeys: Set<BlockKey> { Set(entries.values.filter { $0.layer != nil }.map(\.key)) }
    var _mountCount: Int { mountCount }
    var _pendingTeardowns: Int { teardownQueue.count }
    func _layer(for key: BlockKey) -> CALayer? { entries[key]?.layer }
}
#endif
#endif
