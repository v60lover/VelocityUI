// RecordingMediaSink.swift

#if canImport(UIKit)
import Foundation
@_spi(Diagnostics) @testable import VelocityUI

/// Test sink that records every call in order.
@MainActor
final class RecordingMediaSink: MediaVisibilitySink {
    enum Event: Equatable {
        case mount(BlockKey, MediaKind)
        case unmount(BlockKey)
        case bucket(BlockKey, Int)
    }

    private(set) var events: [Event] = []
    private(set) var backgroundCount = 0
    private(set) var foregroundCount = 0
    private(set) var memoryWarningCount = 0

    func mediaDidMount(_ key: BlockKey, kind: MediaKind) { events.append(.mount(key, kind)) }
    func mediaDidUnmount(_ key: BlockKey) { events.append(.unmount(key)) }
    func mediaVisibilityDidChange(_ key: BlockKey, bucket: Int) { events.append(.bucket(key, bucket)) }
    func mediaAppDidEnterBackground() { backgroundCount += 1 }
    func mediaAppWillEnterForeground() { foregroundCount += 1 }
    func mediaDidReceiveMemoryWarning() { memoryWarningCount += 1 }

    func events(for key: BlockKey) -> [Event] {
        events.filter {
            switch $0 {
            case .mount(let k, _), .unmount(let k), .bucket(let k, _): return k == key
            }
        }
    }

    func buckets(for key: BlockKey) -> [Int] {
        events(for: key).compactMap { if case .bucket(_, let b) = $0 { return b } else { return nil } }
    }
}
#endif
