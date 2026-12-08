// VideoFileStore.swift

#if canImport(UIKit)
import CryptoKit
import Foundation

/// Disk cache of whole video files, so playback starts from a local file. One file per remote
/// URL, named by its SHA-256. Files over `maxFileBytes` are not cached (they stream); the folder
/// is trimmed oldest-first to `maxTotalBytes` after each download.
struct VideoFileStore: Sendable {
    let directory: URL
    let session: URLSession
    let maxFileBytes: Int
    let maxTotalBytes: Int

    static func defaultDirectory() -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VelocityUI-video", isDirectory: true)
    }

    func localURL(for url: URL) -> URL? {
        let path = destination(for: url)
        return FileManager.default.fileExists(atPath: path.path) ? path : nil
    }

    /// Downloads `url` into the cache. Silent on failure; the player then streams.
    func download(_ url: URL) async {
        if let size = await remoteSize(of: url), size > maxFileBytes { return }
        guard let (temp, response) = try? await session.download(from: url),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return }
        let fm = FileManager.default
        defer { try? fm.removeItem(at: temp) }
        let size = (try? fm.attributesOfItem(atPath: temp.path)[.size] as? Int) ?? 0
        guard size > 0, size <= maxFileBytes else { return }
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let dest = destination(for: url)
        try? fm.removeItem(at: dest)
        guard (try? fm.moveItem(at: temp, to: dest)) != nil else { return }
        trim()
    }

    private func remoteSize(of url: URL) async -> Int? {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await session.data(for: request) else { return nil }
        let length = response.expectedContentLength
        return length > 0 ? Int(length) : nil
    }

    private func destination(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension
        return directory.appendingPathComponent(name).appendingPathExtension(ext)
    }

    private func trim() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else { return }
        var entries = files.compactMap { file -> (URL, Date, Int)? in
            guard let values = try? file.resourceValues(forKeys: Set(keys)) else { return nil }
            return (file, values.contentModificationDate ?? .distantPast, values.fileSize ?? 0)
        }
        var total = entries.reduce(0) { $0 + $1.2 }
        entries.sort { $0.1 < $1.1 }
        for (file, _, size) in entries where total > maxTotalBytes {
            try? fm.removeItem(at: file)
            total -= size
        }
    }
}
#endif
