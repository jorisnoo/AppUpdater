import CAppUpdaterArchive
import Foundation

public struct UpdateLimits: Sendable {
    public let maximumDownloadBytes: Int64
    public let maximumExtractedBytes: Int64
    public let maximumEntries: Int

    public init(maximumDownloadBytes: Int64 = 2 << 30, maximumExtractedBytes: Int64 = 4 << 30,
                maximumEntries: Int = 100_000) {
        precondition(maximumDownloadBytes > 0 && maximumExtractedBytes > 0 && maximumEntries > 0)
        self.maximumDownloadBytes = maximumDownloadBytes
        self.maximumExtractedBytes = maximumExtractedBytes
        self.maximumEntries = maximumEntries
    }

    // Check every provider's file, including providers that don't report progress.
    func inspect(_ url: URL) throws {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard let size, size <= maximumDownloadBytes else { throw UpdateLimitError.download }

        guard let reader = archive_read_new() else { throw AppUpdater.Error.unzipFailed }
        defer { archive_read_free(reader) }
        guard archive_read_support_filter_gzip(reader) == ARCHIVE_OK,
              archive_read_support_filter_bzip2(reader) == ARCHIVE_OK,
              archive_read_support_filter_xz(reader) == ARCHIVE_OK,
              archive_read_support_format_zip(reader) == ARCHIVE_OK,
              archive_read_support_format_tar(reader) == ARCHIVE_OK,
              archive_read_open_filename(reader, url.path, 64 * 1024) == ARCHIVE_OK else {
            throw AppUpdater.Error.unzipFailed
        }

        var bytesLeft = maximumExtractedBytes
        var entriesLeft = maximumEntries
        while true {
            try Task.checkCancellation()
            var header: OpaquePointer?
            let result = archive_read_next_header(reader, &header)
            if result == ARCHIVE_EOF { return }
            guard result == ARCHIVE_OK, let header, let name = archive_entry_pathname(header),
                  archive_entry_size_is_set(header) != 0 else { throw AppUpdater.Error.unzipFailed }
            let path = String(cString: name)
            guard !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else {
                throw AppUpdater.Error.pathTraversalDetected
            }
            guard entriesLeft > 0 else { throw UpdateLimitError.entries }
            entriesLeft -= 1
            let bytes = archive_entry_size(header)
            guard bytes >= 0, bytes <= bytesLeft else { throw UpdateLimitError.extracted }
            bytesLeft -= bytes
        }
    }
}

public enum UpdateLimitError: LocalizedError {
    case download, extracted, entries

    public var errorDescription: String? {
        switch self {
        case .download: "The update download exceeds the allowed size."
        case .extracted: "The update is too large to unpack."
        case .entries: "The update contains too many files."
        }
    }
}
