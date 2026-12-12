// ColdStartTests.swift

import XCTest
@testable import BenchmarkHost

final class ColdStartTests: XCTestCase {
    func testWipeEmptiesTheCachesDirectory() throws {
        let fm = FileManager.default
        let caches = try XCTUnwrap(fm.urls(for: .cachesDirectory, in: .userDomainMask).first)
        let folder = caches.appendingPathComponent("cold-start-probe", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: folder.appendingPathComponent("photo.jpg"))
        ColdStart.wipeCaches()
        XCTAssertFalse(fm.fileExists(atPath: folder.path), "a cached photo from an earlier run must be gone")
    }
}
