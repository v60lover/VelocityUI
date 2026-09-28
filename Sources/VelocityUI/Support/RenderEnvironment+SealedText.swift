// RenderEnvironment+SealedText.swift

#if canImport(UIKit)
import CoreGraphics

extension RenderEnvironment {
    /// Keeps a sealed paragraph's pixels in the resident tier: one bitmap under the block key, or
    /// one entry per tile under its tile keys. Tiles are never composed into a full-height image.
    func storeSealed(_ sealed: SealedHotText, for key: BlockKey) {
        switch sealed {
        case .bitmap(let size, let image):
            visibleBlockStore.store(image, size: size, for: key)
        case .tiles(let tiles):
            for (k, image) in tiles.images.enumerated() {
                visibleBlockStore.store(image, size: textBitmapPointSize(image, scale: tiles.grid.scale), for: key.tile(k))
            }
        }
    }
}
#endif
