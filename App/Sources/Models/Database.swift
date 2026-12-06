import Foundation
import SwiftData

/// Why the database couldn't be opened. Shown on the recovery screen.
struct DatabaseFailure: Error {
    let summary: String      // one plain sentence, e.g. "The workout database couldn't be opened."
    let details: String      // String(describing: error), for "Show details" / copying
}

@MainActor
enum Database {
    /// Where SwiftData keeps the store by default: `default.store` in Application Support of the app group container
    /// (the app has an App Group entitlement), or of the app's own container without one. Asking SwiftData keeps the
    /// explicit URL on exactly the file existing users' data is in; a test asserts the two never differ.
    static var defaultStoreURL: URL { ModelConfiguration().url }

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
    static func open(url: URL = defaultStoreURL) -> Result<ModelContainer, DatabaseFailure> {
        #if DEBUG
        if simulateFailure {
            return .failure(DatabaseFailure(summary: "Simulated failure (debug).", details: "-simulateDatabaseFailure"))
        }
        #endif
        // An interrupted backup leaves a staging folder; the originals are intact then, so just drop it.
        DatabaseFiles.removePartialBackups(storeURL: url)
        // A backup that stopped part-way through removing the old files: finish before opening, or the old store
        // could open without its WAL.
        DatabaseFiles.finishPendingCleanups(storeURL: url)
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
