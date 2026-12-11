// IconNode.swift

import Foundation
import CoreGraphics

/// SF Symbol stroke weight. Raw values match `UIImage.SymbolWeight`.
public enum VIconWeight: Int, Sendable, Hashable {
    case ultraLight = 1, thin, light, regular, medium, semibold, bold, heavy, black
}

/// Where an icon's glyph comes from.
public enum IconSource: Sendable, Hashable {
    /// An SF Symbol, e.g. `"heart.fill"`.
    case system(String)
    /// An asset-catalog image, looked up in the bundle at `bundlePath`.
    case asset(String, bundlePath: String)
}

/// Flattened `IconNode`. `size` is the only geometry; glyph, weight and tint are paint.
public struct IconDescriptor: Sendable, Hashable {
    public let source: IconSource
    /// Side of the square box, in points.
    public let size: CGFloat
    public let weight: VIconWeight
    /// Nil draws an asset in its own colors; a symbol without a tint draws in `.primary`.
    public let tint: VColorDescriptor?

    public init(source: IconSource, size: CGFloat, weight: VIconWeight, tint: VColorDescriptor?) {
        self.source = source
        self.size = size
        self.weight = weight
        self.tint = tint
    }

    public var layoutHash: Int {
        var h = Hasher()
        h.combine("icon")
        h.combine(size)
        return h.finalize()
    }

    public var appearanceHash: Int {
        var h = Hasher()
        h.combine(source)
        h.combine(weight)
        h.combine(tint)
        return h.finalize()
    }
}

/// A small local icon: an SF Symbol or an asset-catalog image, drawn synchronously in the cell.
///
/// The box is `size` x `size` points, so measuring needs no I/O. Swapping the glyph or tint
/// (`"heart"` -> `"heart.fill"`) is an appearance-only change: the cell is not re-measured and
/// no other media in the cell is re-fetched.
public struct IconNode: RenderNode {
    public let descriptor: IconDescriptor

    /// An SF Symbol drawn at `size` points, aspect-fit in a square box.
    public init(systemName: String, size: CGFloat, weight: VIconWeight = .regular, tint: VColorDescriptor = .primary) {
        descriptor = IconDescriptor(source: .system(systemName), size: size, weight: weight, tint: tint)
    }

    /// An asset-catalog image aspect-fit in a `size` x `size` box. `tint` nil keeps the image's own colors.
    public init(named name: String, bundle: Bundle = .main, size: CGFloat, tint: VColorDescriptor? = nil) {
        descriptor = IconDescriptor(
            source: .asset(name, bundlePath: bundle.bundlePath), size: size, weight: .regular, tint: tint)
    }

    public var layoutHash: Int { descriptor.layoutHash }
    public var appearanceHash: Int { descriptor.appearanceHash }
}
