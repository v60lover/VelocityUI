// TextRasterGeometry.swift

import CoreGraphics

/// The bitmap canvas includes ink overhang and pixel rounding, unlike typographic measurement.
nonisolated func textBitmapPointSize(_ image: CGImage, scale: CGFloat) -> CGSize {
    CGSize(width: CGFloat(image.width) / max(1, scale), height: CGFloat(image.height) / max(1, scale))
}

/// Retains measured glyph origins and wrapping while giving resize layers the actual canvas.
nonisolated func textRasterFrames(_ fragments: [Fragment], artifacts: [TextBitmapArtifact]) -> [Fragment] {
    let sizes = Dictionary(artifacts.map { ($0.fragmentID, $0.tile?.blockSize ?? $0.size) }, uniquingKeysWith: { _, new in new })
    return fragments.map { fragment in
        guard case .text(let descriptor) = fragment.content else { return fragment }
        if case .body = descriptor.codeBlockRole { return fragment }
        guard let size = sizes[fragment.id] else { return fragment }
        return Fragment(
            id: fragment.id, blockID: fragment.blockID, content: fragment.content,
            frame: CGRect(origin: fragment.frame.origin, size: size)
        )
    }
}

/// Both immutable arrays remain retained while their storage identity is compared.
nonisolated func sameFragmentSnapshot(_ lhs: [Fragment], _ rhs: [Fragment]) -> Bool {
    lhs.withUnsafeBufferPointer { left in
        rhs.withUnsafeBufferPointer { right in
            left.count == right.count && left.baseAddress == right.baseAddress
        }
    }
}
