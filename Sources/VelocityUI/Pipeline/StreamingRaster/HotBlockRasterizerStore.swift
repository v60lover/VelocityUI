// HotBlockRasterizerStore.swift

#if canImport(UIKit)
import UIKit
import SwaTex
import SwaTexRender

/// Per-`BlockKey` lifecycle owner for `HotBlockRasterizer`. At most one live rasterizer
/// per hot key — only the trailing block is ever hot — so a dictionary-keyed store is
/// enough. `@MainActor`, no locking: touched only from the synchronous scroll path.
@MainActor
public final class HotBlockRasterizerStore {
    struct Entry {
        let rasterizer: HotBlockRasterizer
        var contentHash: Int
    }

    private(set) var entries: [BlockKey: Entry] = [:]

    public init() {}

    /// Appends `descriptor`'s current content to the hot rasterizer owned by `key`,
    /// creating one on first call for that key. Returns the block's pixels as tiles
    /// (`HotBlockRasterizer.content`). `formulaCache`/`fontProvider` should be
    /// `RenderEnvironment.formulaCache`/`.mathFontProvider` — same instances the sealed path
    /// uses — so hot and sealed inline-math renders agree.
    func append(
        _ descriptor: TextDescriptor, width: CGFloat, scale: CGFloat, contentHash: Int, for key: BlockKey,
        formulaCache: FormulaCache? = nil, fontProvider: KaTeXFontProvider? = nil,
        observer: RasterDiagnosticsObserver? = nil
    ) -> (height: CGFloat, content: CodeBodyLayerContent?) {
        let rasterizer = entries[key]?.rasterizer ?? HotBlockRasterizer()
        let result = rasterizer.append(descriptor, width: width, scale: scale, formulaCache: formulaCache, fontProvider: fontProvider)
        entries[key] = Entry(rasterizer: rasterizer, contentHash: contentHash)
        if let observer, result.content != nil, rasterizer.canvasPixelWidth > 0 {
            observer.emit(.rasterWork(
                key: key, kind: .text, pixelWidth: rasterizer.canvasPixelWidth,
                pixelHeight: rasterizer.lastRedrawnPixelArea / rasterizer.canvasPixelWidth,
                copiedPixelArea: 0
            ))
        }
        return result
    }

    /// The live tiles for `key`, or `nil` when it has no hot rasterizer — lets a remount paint
    /// the hot block without another append.
    func content(for key: BlockKey) -> CodeBodyLayerContent? {
        entries[key]?.rasterizer.content
    }

    /// Seals `key`'s hot rasterizer: always removes the entry. Returns the final bitmap
    /// only if `expectedContentHash` matches the content last appended — a mismatch means
    /// the block grew further after this round closed, and the caller must fall back to
    /// a full re-measure.
    func finalize(_ key: BlockKey, expectedContentHash: Int) -> (size: CGSize, image: CGImage)? {
        guard let entry = takeEntry(key) else { return nil }
        guard entry.contentHash == expectedContentHash else { return nil }
        return entry.rasterizer.finish()
    }

    /// Removes and returns `key`'s entry; shared by `finalize` and `seal`.
    func takeEntry(_ key: BlockKey) -> Entry? { entries.removeValue(forKey: key) }

    /// Tears down every hot rasterizer for a key that scrolled out of the working range — mirrors
    /// `FrozenBitmapStore.evict(_ keysThatLeft:)`, called at the same sweep site.
    func evict(_ keys: Set<BlockKey>) {
        for key in keys {
            entries.removeValue(forKey: key)
        }
    }
}
#endif
