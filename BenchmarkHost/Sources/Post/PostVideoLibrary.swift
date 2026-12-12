// PostVideoLibrary.swift

import Foundation

/// Local clips for the post feed, bundled from Resources/PostVideos by
/// scripts/PostVideos/fetch.sh. Local files keep the network out of the measurement.
enum PostVideoLibrary {
    static let clipCount = 5
    /// All clips are 16:9.
    static let aspectRatio = 16.0 / 9.0

    static var directory: URL { Bundle.main.bundleURL.appendingPathComponent("PostVideos", isDirectory: true) }

    static func video(at index: Int) -> PostItem.Video {
        let name = "clip\(index % clipCount)"
        return PostItem.Video(
            url: directory.appendingPathComponent("\(name).mp4"),
            posterURL: directory.appendingPathComponent("\(name).jpg"),
            aspectRatio: aspectRatio
        )
    }

    /// False when fetch.sh was not run before building: the feed would show empty video boxes.
    static var isInstalled: Bool {
        (0..<clipCount).allSatisfy { FileManager.default.fileExists(atPath: video(at: $0).url.path) }
    }
}
