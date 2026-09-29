// CodeBodyTileComposer.swift

#if canImport(UIKit)
import UIKit

/// Cuts grid tiles out of a sealed code body's chunk list, so a seal hands over bounded tiles
/// instead of one whole-body bitmap. Only the chunks touching the tile are drawn.
enum CodeBodyTileComposer {
    /// Tile `k` of `content` (chunks stacked from y = 0, then the tail), full canvas width.
    static func composeTile(_ k: Int, grid: TextTileGrid, content: CodeBodyLayerContent) -> CGImage? {
        let width = content.totalSize.width
        let bandTop = CGFloat(k) * grid.pointHeight
        let bandHeight = grid.bandHeight(ofTile: k)
        guard width > 0, bandHeight > 0, k >= 0, k < grid.count else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = grid.scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: bandHeight), format: format)
        let image = renderer.image { _ in
            var y: CGFloat = 0
            for chunk in content.chunks {
                defer { y += chunk.size.height }
                guard let image = chunk.image, y + chunk.size.height > bandTop, y < bandTop + bandHeight else { continue }
                UIImage(cgImage: image, scale: grid.scale, orientation: .up).draw(at: CGPoint(x: 0, y: y - bandTop))
            }
            if let tail = content.tailImage {
                UIImage(cgImage: tail, scale: grid.scale, orientation: .up).draw(at: CGPoint(x: 0, y: y - bandTop))
            }
        }.cgImage
        return image
    }
}
#endif
