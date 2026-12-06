import Foundation

/// The files that make up a SwiftData store, and moving/archiving them for the recovery screen.
nonisolated enum DatabaseFiles {
    private static let backupsFolder = "Recovered"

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

    /// Test-only seams: closures that can throw part-way through `moveAside` to simulate an interruption.
    struct Hooks {
        /// Called after the n-th item (1-based) has been copied into the staging folder.
        var afterCopy: (Int) throws -> Void = { _ in }
        /// Called after the n-th original (1-based) has been removed.
        var afterRemove: (Int) throws -> Void = { _ in }
    }

    /// Backs up `items(for:)` into `<store directory>/Recovered/<yyyy-MM-dd-HHmmss>/` (POSIX locale, the given time
    /// zone), removes the originals, and returns that folder. Throws if nothing exists to back up.
    ///
    /// Copy, verify, then delete, so an interruption can never split a store from its WAL:
    /// 1. Every item is copied into `<stamp>.partial/`.
    /// 2. Each copy is checked against its original (same size; folders: same file count and total size).
    /// 3. The staging folder is renamed to `<stamp>/` in one step.
    /// 4. A `.cleanup-pending` marker (holding the store's file name) is written into the backup.
    /// 5. The originals go: `-wal`, `-shm`, the support folder, and the main store last. Then the marker is deleted.
    /// A failure before step 3 deletes the staging folder and leaves the originals untouched. A leftover `.partial`
    /// folder (killed mid-copy) is removed by `removePartialBackups` before the database is opened; the originals are
    /// intact then. If the app stops during step 5, the marker tells `finishPendingCleanups` (run by `Database.open`
    /// before SwiftData opens anything) to finish removing that store's originals. Without it the next launch could
    /// open the old store with its WAL already gone, which silently shows older data.
    static func moveAside(storeURL: URL, now: Date = .now, timeZone: TimeZone = .current, hooks: Hooks = Hooks()) throws -> URL {
        let fileManager = FileManager.default
        let existing = items(for: storeURL)
        guard !existing.isEmpty else {
            throw DatabaseFilesError.message("There are no database files to move.")
        }
        let root = backupsRoot(for: storeURL)
        let stamp = stamp("yyyy-MM-dd-HHmmss", now, timeZone)
        var name = stamp
        var suffix = 1
        while fileManager.fileExists(atPath: root.appending(path: name).path(percentEncoded: false)) {
            name = "\(stamp)-\(suffix)"
            suffix += 1
        }
        let staging = root.appending(path: name + partialSuffix)
        let final = root.appending(path: name)

        do {
            try? fileManager.removeItem(at: staging)
            try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
            for (index, item) in existing.enumerated() {
                let copy = staging.appending(path: item.lastPathComponent)
                do {
                    try fileManager.copyItem(at: item, to: copy)
                } catch {
                    throw DatabaseFilesError.message("Couldn't copy \(item.lastPathComponent): \(error.localizedDescription)")
                }
                try hooks.afterCopy(index + 1)
            }
            for item in existing {
                let copy = staging.appending(path: item.lastPathComponent)
                guard fingerprint(of: item) == fingerprint(of: copy) else {
                    throw DatabaseFilesError.message("The copy of \(item.lastPathComponent) doesn't match the original.")
                }
            }
            try fileManager.moveItem(at: staging, to: final)
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }

        let marker = final.appending(path: pendingMarker)
        do {
            try Data(storeURL.lastPathComponent.utf8).write(to: marker)
        } catch {
            // The backup is complete but nothing is removed yet, so the originals are still a consistent set.
            throw DatabaseFilesError.message("Couldn't mark the backup for cleanup: \(error.localizedDescription)")
        }
        let order = existing.sorted { removalRank($0) < removalRank($1) }
        for (index, item) in order.enumerated() {
            do {
                try fileManager.removeItem(at: item)
                try hooks.afterRemove(index + 1)
            } catch {
                throw DatabaseFilesError.message("Couldn't remove \(item.lastPathComponent) after backing it up: \(error.localizedDescription)")
            }
        }
        try? fileManager.removeItem(at: marker)
        return final
    }

    /// Finishes a `moveAside` that was interrupted while removing originals: for every backup marked pending for this
    /// store, removes the store's remaining files (in the same order) that the backup holds an identical copy of,
    /// then deletes the marker. An original that differs from its backup is left alone.
    static func finishPendingCleanups(storeURL: URL) {
        let fileManager = FileManager.default
        for backup in recoveredBackups(storeURL: storeURL) {
            let marker = backup.appending(path: pendingMarker)
            guard let data = try? Data(contentsOf: marker),
                  String(data: data, encoding: .utf8) == storeURL.lastPathComponent else { continue }
            var complete = true
            for item in items(for: storeURL).sorted(by: { removalRank($0) < removalRank($1) }) {
                let copy = backup.appending(path: item.lastPathComponent)
                guard fingerprint(of: item) == fingerprint(of: copy) else { continue }
                do { try fileManager.removeItem(at: item) } catch { complete = false }
            }
            if complete { try? fileManager.removeItem(at: marker) }
        }
    }

    private static let pendingMarker = ".cleanup-pending"

    /// Deletes staging folders an interrupted `moveAside` left under `Recovered/`.
    static func removePartialBackups(storeURL: URL) {
        let root = backupsRoot(for: storeURL)
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where folder.lastPathComponent.hasSuffix(partialSuffix) {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private static let partialSuffix = ".partial"

    private static func backupsRoot(for storeURL: URL) -> URL {
        storeURL.deletingLastPathComponent().appending(path: backupsFolder)
    }

    /// WAL and SHM first, then the support folder, the main store last.
    private static func removalRank(_ url: URL) -> Int {
        let name = url.lastPathComponent
        if name.hasSuffix("-wal") { return 0 }
        if name.hasSuffix("-shm") { return 1 }
        if name.hasPrefix(".") { return 2 }
        return 3
    }

    /// File count and total byte size, recursively for folders.
    private static func fingerprint(of url: URL) -> [Int] {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory) else { return [-1, -1] }
        guard isDirectory.boolValue else {
            let attributes = try? fileManager.attributesOfItem(atPath: url.path(percentEncoded: false))
            return [1, (attributes?[.size] as? Int) ?? -1]
        }
        var count = 0, total = 0
        let walker = fileManager.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [])
        while let child = walker?.nextObject() as? URL {
            let values = try? child.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            if values?.isRegularFile == true {
                count += 1
                total += values?.fileSize ?? 0
            }
        }
        return [count, total]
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

    /// Backup folders made by `moveAside` next to `storeURL`, newest first.
    static func recoveredBackups(storeURL: URL) -> [URL] {
        let root = storeURL.deletingLastPathComponent().appending(path: backupsFolder)
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return folders
            .filter { !$0.lastPathComponent.hasSuffix(partialSuffix) }
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// The date a backup folder was made, from its name.
    static func date(ofBackup folder: URL, timeZone: TimeZone = .current) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.date(from: folder.lastPathComponent)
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
