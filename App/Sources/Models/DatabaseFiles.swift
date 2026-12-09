import Foundation

/// The files that make up a SwiftData store, and zipping them for sharing. Nothing here moves or deletes a store.
nonisolated enum DatabaseFiles {
    /// Existing items for the store at `storeURL`: the store itself, "-wal", "-shm" and the external-storage folder
    /// ".<name without extension>_SUPPORT" (".default_SUPPORT" for default.store). Only those that exist.
    static func items(for storeURL: URL) -> [URL] {
        let directory = storeURL.deletingLastPathComponent()
        let name = storeURL.lastPathComponent
        let base = storeURL.deletingPathExtension().lastPathComponent
        let candidates = [storeURL,
                          directory.appending(path: name + "-wal"),
                          directory.appending(path: name + "-shm"),
                          directory.appending(path: ".\(base)_SUPPORT")]
        return candidates.filter { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    }

    /// Copies `items` into a temporary folder named "Spotter database <yyyy-MM-dd HHmm>", zips it with
    /// `NSFileCoordinator.coordinate(readingItemAt:options: .forUploading)` and copies the zip to
    /// `FileManager.default.temporaryDirectory/<UUID>/Spotter database <yyyy-MM-dd HHmm>.zip`.
    /// Returns the zip URL. Throws if `items` is empty.
    static func archive(_ items: [URL], now: Date = .now, timeZone: TimeZone = .current) throws -> URL {
        guard !items.isEmpty else { throw DatabaseFilesError.message("There are no database files to share.") }
        let fileManager = FileManager.default
        let name = "Spotter database \(stamp("yyyy-MM-dd HHmm", now, timeZone))"
        let staging = fileManager.temporaryDirectory.appending(path: "\(name)-staging-\(UUID().uuidString)")
        let folder = staging.appending(path: name)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }
        for item in items {
            try fileManager.copyItem(at: item, to: folder.appending(path: item.lastPathComponent))
        }

        // Its own folder, so a second export can't overwrite a zip a share sheet is still offering.
        let outputFolder = fileManager.temporaryDirectory.appending(path: UUID().uuidString)
        try fileManager.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        let destination = outputFolder.appending(path: "\(name).zip")
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinationError) { zipped in
            do {
                try fileManager.copyItem(at: zipped, to: destination)
            } catch {
                copyError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
        return destination
    }

    private static func stamp(_ format: String, _ date: Date, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}

nonisolated enum DatabaseFilesError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case let .message(text): text
        }
    }
}
