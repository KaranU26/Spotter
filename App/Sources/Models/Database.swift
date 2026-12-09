import Foundation
import SwiftData

/// Why the database couldn't be opened. Shown on the recovery screen.
struct DatabaseFailure: Error {
    let summary: String      // one plain sentence, e.g. "The workout database couldn't be opened."
    let details: String      // String(describing: error), for "Show details" / copying
}

/// Which store file the app opens. The old database is never moved or deleted: "Start fresh" only saves the name of a
/// new store file next to it, and that one saved setting is the whole switch.
nonisolated enum DatabaseLocation {
    static let activeKey = "activeStoreFileName"

    /// SwiftData's default store: `default.store` in Application Support of the app group container (the app has an
    /// App Group entitlement), or of the app's own container without one. Asking SwiftData keeps the explicit URL on
    /// exactly the file existing users' data is in; a test asserts the two never differ.
    static var defaultStoreURL: URL { ModelConfiguration().url }

    private static var defaultDirectory: URL { defaultStoreURL.deletingLastPathComponent() }

    /// "fresh-yyyyMMdd-HHmmss.store", optionally with a "-2", "-3"… counter.
    private static func isFreshName(_ name: String) -> Bool {
        name.wholeMatch(of: /fresh-\d{8}-\d{6}(-\d+)?\.store/) != nil
    }

    /// The store the app opens: the file named under `activeKey` in the same folder as the default store, or the default
    /// store when nothing valid is saved (every install until the first Start fresh). A saved name that isn't a plain
    /// "fresh-….store" file name (path separators, "..") is ignored.
    static func activeStoreURL(defaults: UserDefaults = .standard, directory: URL? = nil) -> URL {
        let folder = directory ?? defaultDirectory
        if let name = defaults.string(forKey: activeKey), isFreshName(name) {
            return folder.appending(path: name)
        }
        return folder.appending(path: "default.store")
    }

    /// Points the app at a new, not-yet-existing store "fresh-<yyyyMMdd-HHmmss>.store" (POSIX, UTC; "-2", "-3"… if a
    /// file with that name exists) and returns its URL. Writes only the setting: no file is created, moved or deleted.
    @discardableResult
    static func startFresh(now: Date = .now, defaults: UserDefaults = .standard, directory: URL? = nil) -> URL {
        let folder = directory ?? defaultDirectory
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: now)
        var name = "fresh-\(stamp).store"
        var counter = 2
        // A name is taken if any member of its family exists, not just the main file.
        while !DatabaseFiles.items(for: folder.appending(path: name)).isEmpty {
            name = "fresh-\(stamp)-\(counter).store"
            counter += 1
        }
        defaults.set(name, forKey: activeKey)
        return folder.appending(path: name)
    }

    /// The store a directory entry belongs to, if it is a member of a "default.store" or "fresh-*.store" family: the
    /// store itself, "<store>-wal", "<store>-shm" or ".<store without extension>_SUPPORT".
    private static func storeName(forEntry entry: String) -> String? {
        var name = entry
        if name.hasSuffix("-wal") || name.hasSuffix("-shm") {
            name = String(name.dropLast(4))
        } else if name.hasPrefix("."), name.hasSuffix("_SUPPORT") {
            name = String(name.dropFirst().dropLast("_SUPPORT".count)) + ".store"
        }
        return (name == "default.store" || isFreshName(name)) ? name : nil
    }

    /// Earlier databases in that folder that aren't active: one entry per `default.store` / "fresh-*.store" for which
    /// any family member still exists (so a database that lost its main file is still listed and shareable), keyed by
    /// the main-file URL, newest first. The date is the main file's creation date, or the newest surviving member's.
    static func earlierStores(defaults: UserDefaults = .standard, directory: URL? = nil) -> [(url: URL, date: Date)] {
        let folder = directory ?? defaultDirectory
        let active = activeStoreURL(defaults: defaults, directory: folder).lastPathComponent
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        let names = Set(entries.compactMap(storeName(forEntry:))).subtracting([active])
        return names
            .map { name -> (url: URL, date: Date) in
                let url = folder.appending(path: name)
                func created(_ item: URL) -> Date? {
                    try? item.resourceValues(forKeys: [.creationDateKey]).creationDate
                }
                let date = created(url)
                    ?? DatabaseFiles.items(for: url).compactMap(created).max()
                    ?? .distantPast
                return (url, date)
            }
            .sorted { $0.date != $1.date ? $0.date > $1.date : $0.url.lastPathComponent < $1.url.lastPathComponent }
    }
}

@MainActor
enum Database {
    /// The current schema.
    static var schema: Schema { Schema(versionedSchema: SchemaV2.self) }

    #if DEBUG
    /// Launch argument that shows the recovery screen without touching the disk.
    static var simulateFailure = ProcessInfo.processInfo.arguments.contains("-simulateDatabaseFailure")
    #endif

    /// Opens (creating or migrating) the store at `url`.
    /// 1. With the migration plan (`AppMigrationPlan`).
    /// 2. If that throws, once more without a plan, exactly as the app did before versioning (SwiftData's automatic
    ///    lightweight migration). This is the safety net if a store's model hash doesn't match `SchemaV1`.
    /// 3. If both throw, `.failure` with the *first* error's details plus the second's.
    static func open(url: URL = DatabaseLocation.activeStoreURL()) -> Result<ModelContainer, DatabaseFailure> {
        #if DEBUG
        if simulateFailure {
            return .failure(DatabaseFailure(summary: "Simulated failure (debug).", details: "-simulateDatabaseFailure"))
        }
        #endif
        // A store is a family of files. If the main file is gone but part of the family survives, opening would
        // silently create an empty database beside the leftovers; show the recovery screen instead so they can be shared.
        let survivors = DatabaseFiles.items(for: url)
        if !survivors.isEmpty, !survivors.contains(url) {
            return .failure(DatabaseFailure(
                summary: "Part of your workout database is missing.",
                details: "Missing: \(url.lastPathComponent)\nStill present:\n"
                    + survivors.map { "- " + $0.lastPathComponent }.joined(separator: "\n")))
        }
        // SwiftData creates Application Support for its default store, but not for an explicit URL.
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let schema = Self.schema
        let config = ModelConfiguration(schema: schema, url: url)
        let first: Error
        do {
            return .success(try ModelContainer(for: schema, migrationPlan: AppMigrationPlan.self, configurations: config))
        } catch {
            print("⚠️ Opening the database with the migration plan failed: \(error)")
            first = error
        }
        do {
            return .success(try ModelContainer(for: schema, configurations: config))
        } catch {
            print("⚠️ Opening the database without the migration plan failed: \(error)")
            return .failure(DatabaseFailure(
                summary: "The workout database couldn't be opened.",
                details: "With migration plan:\n\(String(describing: first))\n\nWithout migration plan:\n\(String(describing: error))"))
        }
    }
}
