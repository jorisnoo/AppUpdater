import XCTest
@testable import AppUpdater

final class UpdateLimitsTests: XCTestCase {
    func testLimitsApplyToTheWholeArchiveBeforeExtraction() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("Source")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        for file in ["first", "second"] {
            try Data(repeating: 0, count: 4096).write(to: source.appendingPathComponent(file))
        }
        for suffix in ["zip", "tar.gz"] {
            let archive = root.appendingPathComponent("files." + suffix)
            let tar = Process()
            tar.currentDirectoryURL = source
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tar.arguments = ["-acf", archive.path, "first", "second"]
            _ = try await tar.launching()
            let bytes = Int64(try XCTUnwrap(archive.resourceValues(forKeys: [.fileSizeKey]).fileSize))
            try UpdateLimits(maximumDownloadBytes: bytes, maximumExtractedBytes: 8192, maximumEntries: 2).inspect(archive)
            let cases: [(UpdateLimits, UpdateLimitError)] = [
                (.init(maximumDownloadBytes: bytes - 1), .download),
                (.init(maximumExtractedBytes: 8191), .extracted),
                (.init(maximumEntries: 1), .entries)
            ]
            for (limits, failure) in cases {
                do {
                    _ = try await unzip(archive, limits: limits)
                    XCTFail("Expected limit failure")
                } catch let error as UpdateLimitError {
                    XCTAssertEqual(error, failure)
                }
                XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("first").path))
            }
        }
    }
}
