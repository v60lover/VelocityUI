// HotBlockRasterizer+TestHooks.swift

#if canImport(UIKit)
import UIKit

/// Stored test-only observability state for `HotBlockRasterizer`. A plain class rather than an
/// `extension HotBlockRasterizer` member because extensions forbid stored properties. Not
/// `#if`-gated: production code writes these fields; only the re-exposing extension is.
final class HotBlockRasterizerTestHooks {
    /// Line fragments drawn by the most recent append (0 on the reset path, which draws through
    /// `rasterizeText`).
    var lastRedrawnFragmentCount = 0
    /// Layout fragments enumerated by the most recent incremental append's tail walk
    /// (VelocityUI-5k8h): distinct from lines drawn, since one paragraph is one fragment.
    var lastWalkedFragmentCount = 0
    /// `true` when the most recent append re-rendered only dirty tiles instead of resetting.
    var lastAppendWasIncremental = false

    func beginAppend() {
        lastRedrawnFragmentCount = 0
        lastWalkedFragmentCount = 0
        lastAppendWasIncremental = false
    }
}

#if canImport(XCTest)
extension HotBlockRasterizer {
    var _debugLastRedrawnFragmentCount: Int { _testHooks.lastRedrawnFragmentCount }
    var _debugLastWalkedFragmentCount: Int { _testHooks.lastWalkedFragmentCount }
    var _debugLastAppendWasIncremental: Bool { _testHooks.lastAppendWasIncremental }
}
#endif
#endif
