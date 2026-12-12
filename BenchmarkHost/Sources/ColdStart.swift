// ColdStart.swift

import Foundation

enum ColdStart {
    /// Empties Library/Caches and the shared URLCache before any image pipeline opens them,
    /// so every runtime downloads its photos itself. Bundled video clips are not in Caches.
    static func wipeCaches(fileManager: FileManager = .default) {
        URLCache.shared.removeAllCachedResponses()
        guard let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first,
              let entries = try? fileManager.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil)
        else { return }
        for entry in entries { try? fileManager.removeItem(at: entry) }
    }
}
