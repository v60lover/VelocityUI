// RenderEnvironment+DebugSnapshot.swift

#if canImport(UIKit)
import CoreGraphics

extension RenderEnvironment {
    /// Snapshots every image-holding store, plus optional extra owners such as mounted layers.
    /// `LayoutCache` holds no images.
    @MainActor
    @_spi(Diagnostics) public func debugImageReport(extraOwners: [ImageOwnerSnapshot] = []) -> ImageOwnershipReport {
        ImageOwnershipReport(
            [visibleBlockStore.debugImageSnapshot(), bitmapCache.debugImageSnapshot()] + extraOwners
        )
    }
}
#endif
