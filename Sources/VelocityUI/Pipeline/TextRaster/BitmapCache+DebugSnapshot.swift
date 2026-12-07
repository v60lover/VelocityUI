// BitmapCache+DebugSnapshot.swift

import CoreGraphics

extension BitmapCache {
    public func debugImageSnapshot() -> ImageOwnerSnapshot {
        ImageOwnerSnapshot(owner: "bitmapCache", images: state.withLock { $0.entries.values.map(\.bitmap) })
    }
}

extension VisibleBlockStore {
    public func debugImageSnapshot() -> ImageOwnerSnapshot {
        ImageOwnerSnapshot(owner: "visible", images: state.withLock { $0.entries.values.map(\.bitmap) })
    }
}
