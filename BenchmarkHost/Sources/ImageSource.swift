// ImageSource.swift

import Foundation

protocol ImageSource: Sendable {
    func imageData(for item: BenchmarkItem) async -> Data?
    /// URL-keyed variant for posts, which carry several images (avatar + up to 4 photos).
    func imageData(at url: URL) async -> Data?
}
