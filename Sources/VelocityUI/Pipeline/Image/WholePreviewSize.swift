// WholePreviewSize.swift

#if canImport(UIKit)
import CoreGraphics

/// How far past its slot a whole `.fill` preview may reach along its long axis. Bounds memory for
/// panoramas: a 1:10 strip keeps 3 slot-lengths, not 10.
let maxWholePreviewOverflow: CGFloat = 3

/// The point size to decode an image at. A `.fill` image without rounded corners keeps its whole
/// preview at its own aspect, just covering the slot, so a zoom transition can open on the full
/// photo; the cell shows the slot's centre through `contentsRect`. Rounded corners are baked at
/// decode time and must sit on the slot, so those images (and `.fit`, and unknown sources) decode
/// at the slot size as before.
nonisolated func wholePreviewSize(slot: CGSize, source: CGSize?, mode: VContentMode, cornerRadius: CGFloat) -> CGSize {
    guard mode == .fill, cornerRadius == 0, let source, source.width > 0, source.height > 0,
          slot.width > 0, slot.height > 0 else { return slot }
    let cover = contentRect(source: source, in: CGRect(origin: .zero, size: slot), mode: .fill).size
    return CGSize(
        width: min(cover.width, slot.width * maxWholePreviewOverflow),
        height: min(cover.height, slot.height * maxWholePreviewOverflow)
    )
}
#endif
