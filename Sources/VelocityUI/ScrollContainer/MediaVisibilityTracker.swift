// MediaVisibilityTracker.swift

#if canImport(UIKit)
import Foundation

/// One media fragment inside a table: where it lives and the key it reports under.
struct MediaFragmentRef {
    let itemIndex: Int
    let nodeIndex: Int
    let key: BlockKey
    let kind: MediaKind
}

extension MediaFragmentRef {
    /// Every `.gif` / `.video` / `.live` leaf of `table`. Built off the scroll path, whenever tables change.
    static func refs(in table: NodeTable, itemIndex: Int) -> [MediaFragmentRef] {
        var result: [MediaFragmentRef] = []
        var ordinals: [Int: Int]?
        for nodeIndex in table.nodes.indices {
            let kind: MediaKind
            switch table.nodes[nodeIndex] {
            case .gif: kind = .gif
            case .video: kind = .video
            case .live: kind = .live
            default: continue
            }
            let map = ordinals ?? table.leafOrdinals()
            ordinals = map
            let key = BlockKey(
                boxedItemID: table.itemID, index: map[nodeIndex] ?? nodeIndex, blockID: table.blockID(at: nodeIndex))
            result.append(MediaFragmentRef(itemIndex: itemIndex, nodeIndex: nodeIndex, key: key, kind: kind))
        }
        return result
    }
}

/// Turns per-pass fraction reports into change-only sink events. One tracker per reporter (the
/// feed, each shelf). A key not reported during a pass is unmounted at `endPass`.
/// Steady state allocates nothing: lookups and in-place updates on a reserved table.
@MainActor
final class MediaVisibilityTracker {
    private struct State {
        var bucket: Int
        var pass: UInt32
    }

    private let sink: any MediaVisibilitySink
    private var states: [BlockKey: State] = [:]
    private var stale: [BlockKey] = []
    private var pass: UInt32 = 0

    init(sink: any MediaVisibilitySink) { self.sink = sink }

    var isEmpty: Bool { states.isEmpty }

    func beginPass() { pass &+= 1 }

    func report(_ key: BlockKey, kind: MediaKind, fraction: CGFloat) {
        let bucket = MediaVisibilityMath.bucket(for: fraction)
        if let index = states.index(forKey: key) {
            states.values[index].pass = pass
            if states.values[index].bucket != bucket {
                states.values[index].bucket = bucket
                sink.mediaVisibilityDidChange(key, bucket: bucket)
            }
        } else {
            states[key] = State(bucket: 0, pass: pass)
            sink.mediaDidMount(key, kind: kind)
            if bucket != 0 {
                states[key]?.bucket = bucket
                sink.mediaVisibilityDidChange(key, bucket: bucket)
            }
        }
    }

    /// Keeps an already-tracked key alive this pass without a new reading (its layout is not ready).
    func keepIfTracked(_ key: BlockKey) {
        if let index = states.index(forKey: key) { states.values[index].pass = pass }
    }

    func endPass() {
        guard !states.isEmpty else { return }
        stale.removeAll(keepingCapacity: true)
        for (key, state) in states where state.pass != pass { stale.append(key) }
        for key in stale {
            states[key] = nil
            sink.mediaDidUnmount(key)
        }
    }

    func unmountAll() {
        guard !states.isEmpty else { return }
        stale.removeAll(keepingCapacity: true)
        stale.append(contentsOf: states.keys)
        states.removeAll(keepingCapacity: true)
        for key in stale { sink.mediaDidUnmount(key) }
    }
}
#endif
