import Foundation
import HealthKit
import SwiftData
import Testing
import UIKit
@testable import Lift

private final class BundleAnchor {}

private func gregorian(firstWeekday: Int = 2, zone: String = "UTC") -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.firstWeekday = firstWeekday
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

private func utc(_ y: Int, _ m: Int, _ d: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Date {
    gregorian().date(from: DateComponents(year: y, month: m, day: d, hour: hour, minute: minute, second: second))!
}

private func tempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "batch4-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Copies the V1 fixture into a fresh folder (migration rewrites files) and returns the store URL.
@MainActor
private func copyFixture() throws -> URL {
    let fixtures = try #require(Bundle(for: BundleAnchor.self).url(forResource: "Fixtures", withExtension: nil))
    let source = fixtures.appending(path: "V1Store")
    let destination = try tempDirectory()
    for item in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil, options: []) {
        try FileManager.default.copyItem(at: item, to: destination.appending(path: item.lastPathComponent))
    }
    return destination.appending(path: "default.store")
}

@MainActor
private func openFixture() throws -> (container: ModelContainer, url: URL) {
    let url = try copyFixture()
    switch Database.open(url: url) {
    case let .success(container): return (container, url)
    case let .failure(failure):
        Issue.record("Fixture didn't open: \(failure.details)")
        throw failure
    }
}

@MainActor
private final class Counter { var events: [String] = [] }

/// Holds callers in `wait()` until `open()`, whichever happens first.
@MainActor
private final class Gate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var isOpen = false

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        isOpen = true
        continuation?.resume()
        continuation = nil
    }
}

private func memoryContainer() throws -> ModelContainer {
    try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
}

// MARK: - Migration

@MainActor
@Suite("Versioned schema and the V1 fixture")
struct MigrationTests {
    @Test func fixtureOpensAndEveryFieldRoundTrips() throws {
        let (container, _) = try openFixture()
        let context = container.mainContext

        let workouts = try context.fetch(FetchDescriptor<Workout>(sortBy: [SortDescriptor(\.startedAt)]))
        #expect(workouts.count == 2)
        #expect(try context.fetchCount(FetchDescriptor<WorkoutSet>()) == 5)
        #expect(try context.fetchCount(FetchDescriptor<WorkoutExercise>()) == 3)

        let push = try #require(workouts.first { $0.name == "Push Day" })
        #expect(push.startedAt == utc(2026, 11, 30, 18))
        #expect(push.endedAt == push.startedAt.addingTimeInterval(62 * 60))
        #expect(push.notes == "Felt strong")
        #expect(push.healthID == UUID(uuidString: "11111111-1111-1111-1111-111111111111"))
        #expect(push.routineID == UUID(uuidString: "22222222-2222-2222-2222-222222222222"))
        let entries = push.orderedExercises
        #expect(entries.map(\.exerciseID) == ["bench-press", "custom-fixture"])
        #expect(entries[0].order == 0 && entries[0].restSeconds == 120 && entries[0].supersetGroup == 1)
        #expect(entries[1].order == 1 && entries[1].supersetGroup == 1)
        let bench = entries[0].orderedSets
        #expect(bench.map(\.kind) == [.warmup, .normal, .failure])
        #expect(bench.map(\.weight) == [40, 80, 70])
        #expect(bench.map(\.reps) == [10, 8, 12])
        #expect(bench.map(\.rpe) == [nil, 8, nil])
        #expect(bench.allSatisfy { $0.completed })
        #expect(bench[1].completedAt == utc(2026, 11, 30, 18, 20))
        #expect(bench[0].completedAt == nil)
        let curl = entries[1].orderedSets
        #expect(curl.count == 1 && curl[0].weight == 20 && curl[0].reps == 12 && curl[0].completed && curl[0].kind == .normal)

        let evening = try #require(workouts.first { $0.name == "Evening Workout" })
        #expect(evening.endedAt == nil)
        let squat = try #require(evening.exercises.first)
        #expect(squat.exerciseID == "back-squat")
        let squatSet = try #require(squat.sets.first)
        #expect(squat.sets.count == 1 && squatSet.weight == 100 && squatSet.reps == 5 && !squatSet.completed)

        let routines = try context.fetch(FetchDescriptor<Routine>())
        let pull = try #require(routines.first)
        #expect(routines.count == 1)
        #expect(pull.name == "Pull Day")
        #expect(pull.uuid == UUID(uuidString: "33333333-3333-3333-3333-333333333333"))
        #expect(pull.folder == "Main" && pull.order == 2)
        #expect(pull.lastStartedAt == utc(2026, 11, 28))
        let deadlift = try #require(pull.orderedExercises.first)
        #expect(deadlift.exerciseID == "deadlift")
        let planned = deadlift.orderedSets
        #expect(planned.map(\.kind) == [.warmup, .normal])
        #expect(planned.map(\.weight) == [60, 140])
        #expect(planned.map(\.reps) == [5, 5])

        let customs = try context.fetch(FetchDescriptor<CustomExercise>())
        let custom = try #require(customs.first)
        #expect(customs.count == 1)
        #expect(custom.id == "custom-fixture" && custom.name == "Fixture Curl")
        #expect(custom.isArchived)
        #expect(custom.tracking == .weightedReps)
        #expect(custom.secondary == ["forearms"])

        let measurements = try context.fetch(FetchDescriptor<BodyMeasurement>())
        #expect(measurements.count == 2)
        let weight = try #require(measurements.first { $0.kind == .weight })
        #expect(weight.value == 82.5 && weight.fromHealth && weight.date == utc(2026, 11, 29))
        let waist = try #require(measurements.first { $0.kind == .waist })
        #expect(waist.value == 84 && !waist.fromHealth && waist.date == utc(2026, 11, 29))

        let photos = try context.fetch(FetchDescriptor<ProgressPhoto>())
        let photo = try #require(photos.first)
        #expect(photos.count == 1)
        #expect(photo.note == "front" && photo.date == utc(2026, 11, 29))
        #expect(photo.imageData == Data(repeating: 0xAB, count: 64))
    }

    /// Opens the store, runs `body`, and lets the container and every model go before returning.
    private func withStore<T>(_ url: URL, _ body: (ModelContext) throws -> T) throws -> T {
        guard case let .success(container) = Database.open(url: url) else {
            Issue.record("Store didn't open")
            throw CocoaError(.fileReadUnknown)
        }
        return try body(container.mainContext)
    }

    /// uuid by a stable key: workout name, and exercise order plus set order for sets.
    private func uuidsByKey(_ context: ModelContext) throws -> [String: UUID?] {
        var result: [String: UUID?] = [:]
        for workout in try context.fetch(FetchDescriptor<Workout>()) {
            result["W/\(workout.name)"] = workout.uuid
            for entry in workout.exercises {
                for set in entry.sets { result["S/\(workout.name)/\(entry.order)/\(set.order)"] = set.uuid }
            }
        }
        return result
    }

    @Test func backfillGivesEveryRowItsOwnUUIDOnceAndItSurvivesReopening() throws {
        let url = try copyFixture()
        let before = try withStore(url) { try uuidsByKey($0) }
        #expect(before.count == 7)
        #expect(before.values.allSatisfy { $0 == nil })

        let assigned = try withStore(url) { context -> [String: UUID?] in
            #expect(StableIDs.backfill(context) == 7)
            #expect(StableIDs.backfill(context) == 0)
            #expect(!context.hasChanges)
            return try uuidsByKey(context)
        }
        let ids = assigned.values.compactMap { $0 }
        #expect(ids.count == 7)
        #expect(Set(ids).count == 7)

        // A completely fresh open of the same files sees the same ids, and has nothing left to backfill.
        let reopened = try withStore(url) { context -> ([String: UUID?], Int) in
            (try uuidsByKey(context), StableIDs.backfill(context))
        }
        #expect(reopened.0 == assigned)
        #expect(reopened.1 == 0)
    }

    @Test func theMigrationPlanAloneOpensTheFixture() throws {
        let url = try copyFixture()
        let config = ModelConfiguration(schema: Database.schema, url: url)
        let container = try ModelContainer(for: Database.schema, migrationPlan: AppMigrationPlan.self, configurations: config)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<Workout>()) == 2)
    }

    @Test func aCorruptStoreFailsWithDetailsAndAMissingOneIsCreated() throws {
        let corruptDir = try tempDirectory()
        var bytes = [UInt8](repeating: 0, count: 4096)
        for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        try Data(bytes).write(to: corruptDir.appending(path: "default.store"))
        switch Database.open(url: corruptDir.appending(path: "default.store")) {
        case .success: Issue.record("A corrupt store opened")
        case let .failure(failure):
            #expect(!failure.details.isEmpty)
            #expect(!failure.summary.isEmpty)
        }

        let freshDir = try tempDirectory()
        switch Database.open(url: freshDir.appending(path: "default.store")) {
        case let .success(container): #expect(try container.mainContext.fetchCount(FetchDescriptor<Workout>()) == 0)
        case let .failure(failure): Issue.record("A new store failed: \(failure.details)")
        }
    }

    @Test func theExplicitStoreURLIsSwiftDatasDefault() {
        #expect(DatabaseLocation.defaultStoreURL.standardizedFileURL.resolvingSymlinksInPath()
                == ModelConfiguration().url.standardizedFileURL.resolvingSymlinksInPath())
    }
}

// MARK: - Database files and location

@MainActor
@Suite("Database files")
struct DatabaseFilesTests {
    private func fakeStore() throws -> (directory: URL, store: URL) {
        let directory = try tempDirectory()
        let store = directory.appending(path: "x.store")
        try Data("db".utf8).write(to: store)
        try Data("wal".utf8).write(to: directory.appending(path: "x.store-wal"))
        try Data("shm".utf8).write(to: directory.appending(path: "x.store-shm"))
        let support = directory.appending(path: ".x_SUPPORT")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: support.appending(path: "a"))
        return (directory, store)
    }

    @Test func itemsListsTheStoreItsSidecarsAndTheSupportFolder() throws {
        let (_, store) = try fakeStore()
        #expect(Set(DatabaseFiles.items(for: store).map(\.lastPathComponent)) == ["x.store", "x.store-wal", "x.store-shm", ".x_SUPPORT"])
    }

    @Test func archiveZipsEveryItemAndLeavesTheOriginals() throws {
        let (_, store) = try fakeStore()
        let zip = try DatabaseFiles.archive(DatabaseFiles.items(for: store), now: utc(2026, 12, 4, 9, 30), timeZone: TimeZone(identifier: "UTC")!)
        #expect(zip.pathExtension == "zip")
        #expect(zip.lastPathComponent == "Spotter database 2026-12-04 0930.zip")
        let size = try #require(try FileManager.default.attributesOfItem(atPath: zip.path(percentEncoded: false))[.size] as? Int)
        #expect(size > 0)
        #expect(DatabaseFiles.items(for: store).count == 4)
    }

    @Test func archivingNothingThrows() {
        #expect(throws: (any Error).self) { try DatabaseFiles.archive([]) }
    }

    @Test func simultaneousArchivesDontShareAFile() async throws {
        let (_, store) = try fakeStore()
        let items = DatabaseFiles.items(for: store)
        let date = utc(2026, 12, 4, 9, 30)
        let zone = TimeZone(identifier: "UTC")!
        async let first = Task.detached { try DatabaseFiles.archive(items, now: date, timeZone: zone) }.value
        async let second = Task.detached { try DatabaseFiles.archive(items, now: date, timeZone: zone) }.value
        let (a, b) = try await (first, second)
        #expect(a != b)
        #expect(a.lastPathComponent == "Spotter database 2026-12-04 0930.zip")
        #expect(a.lastPathComponent == b.lastPathComponent)
        for zip in [a, b] {
            let data = try Data(contentsOf: zip)
            #expect(!data.isEmpty)
            // Entry names sit uncompressed in the zip's headers and central directory.
            for name in ["x.store", "x.store-wal", "x.store-shm", ".x_SUPPORT/a"] {
                #expect(data.range(of: Data(name.utf8)) != nil, "\(name) missing from \(zip.lastPathComponent)")
            }
        }
    }
}

@MainActor
@Suite("Database location")
struct DatabaseLocationTests {
    private func freshDefaults() -> UserDefaults { UserDefaults(suiteName: "batch4-\(UUID().uuidString)")! }

    private func snapshot(_ directory: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false)) {
            result[name] = try? Data(contentsOf: directory.appending(path: name))
        }
        return result
    }

    @Test func withNothingSavedTheDefaultStoreIsActive() throws {
        let directory = try tempDirectory()
        #expect(DatabaseLocation.activeStoreURL(defaults: freshDefaults(), directory: directory) == directory.appending(path: "default.store"))
        #expect(DatabaseLocation.activeStoreURL(defaults: freshDefaults()) == DatabaseLocation.defaultStoreURL)
    }

    @Test func startFreshOnlyWritesTheSetting() throws {
        let directory = try tempDirectory()
        let old = directory.appending(path: "default.store")
        try Data("old data".utf8).write(to: old)
        let defaults = freshDefaults()
        let before = try snapshot(directory)

        let url = DatabaseLocation.startFresh(now: utc(2026, 12, 7, 15, 4, 5), defaults: defaults, directory: directory)
        #expect(url == directory.appending(path: "fresh-20261207-150405.store"))
        #expect(DatabaseLocation.activeStoreURL(defaults: defaults, directory: directory) == url)
        #expect(try snapshot(directory) == before, "no file was created, moved or deleted")
    }

    @Test func theSameSecondTwiceGetsACounter() throws {
        let directory = try tempDirectory()
        let defaults = freshDefaults()
        let now = utc(2026, 12, 7, 15, 4, 5)
        let first = DatabaseLocation.startFresh(now: now, defaults: defaults, directory: directory)
        try Data("x".utf8).write(to: first)
        let second = DatabaseLocation.startFresh(now: now, defaults: defaults, directory: directory)
        #expect(second.lastPathComponent == "fresh-20261207-150405-2.store")
        try Data("x".utf8).write(to: second)
        #expect(DatabaseLocation.startFresh(now: now, defaults: defaults, directory: directory).lastPathComponent == "fresh-20261207-150405-3.store")
    }

    @Test func invalidSavedNamesAreIgnored() throws {
        let directory = try tempDirectory()
        for bad in ["../x.store", "a/b.store", "", "default.store-wal", "default.store", "fresh-1.store", "fresh-20261207-150405.store/../x"] {
            let defaults = freshDefaults()
            defaults.set(bad, forKey: DatabaseLocation.activeKey)
            #expect(DatabaseLocation.activeStoreURL(defaults: defaults, directory: directory) == directory.appending(path: "default.store"),
                    "saved name \"\(bad)\"")
        }
        let good = freshDefaults()
        good.set("fresh-20261207-150405-2.store", forKey: DatabaseLocation.activeKey)
        #expect(DatabaseLocation.activeStoreURL(defaults: good, directory: directory).lastPathComponent == "fresh-20261207-150405-2.store")
    }

    @Test func earlierStoresListsEverythingButTheActiveOneNewestFirst() throws {
        let directory = try tempDirectory()
        let defaults = freshDefaults()
        func make(_ name: String, created: Date) throws {
            let url = directory.appending(path: name)
            try Data(name.utf8).write(to: url)
            try FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: url.path(percentEncoded: false))
        }
        try make("default.store", created: utc(2026, 1, 1))
        try make("fresh-20260601-000000.store", created: utc(2026, 6, 1))
        try make("fresh-20261207-150405.store", created: utc(2026, 12, 7))
        try make("default.store-wal", created: utc(2026, 12, 8))     // a sidecar, not a store
        try make("notes.txt", created: utc(2026, 12, 9))

        defaults.set("fresh-20261207-150405.store", forKey: DatabaseLocation.activeKey)
        let earlier = DatabaseLocation.earlierStores(defaults: defaults, directory: directory)
        #expect(earlier.map { $0.url.lastPathComponent } == ["fresh-20260601-000000.store", "default.store"])
        #expect(earlier.first?.date == utc(2026, 6, 1))

        // With nothing active-saved, the default store is the active one and so isn't listed.
        let none = DatabaseLocation.earlierStores(defaults: freshDefaults(), directory: directory)
        #expect(none.map { $0.url.lastPathComponent } == ["fresh-20261207-150405.store", "fresh-20260601-000000.store"])
    }

    private func write(_ name: String, in directory: URL, created: Date? = nil) throws {
        let url = directory.appending(path: name)
        try Data(name.utf8).write(to: url)
        if let created {
            try FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: url.path(percentEncoded: false))
        }
    }

    @Test func aMissingMainFileWithSurvivorsFailsToOpenAndNothingIsCreated() throws {
        let directory = try tempDirectory()
        try write("default.store-wal", in: directory)
        try write("default.store-shm", in: directory)
        let url = directory.appending(path: "default.store")
        switch Database.open(url: url) {
        case .success: Issue.record("Opened an empty database beside surviving companions")
        case let .failure(failure):
            #expect(failure.summary == "Part of your workout database is missing.")
            #expect(failure.details.contains("default.store-wal") && failure.details.contains("default.store-shm"))
        }
        #expect(!FileManager.default.fileExists(atPath: url.path(percentEncoded: false)), "no main file was created")
        #expect(DatabaseFiles.items(for: url).map(\.lastPathComponent).sorted() == ["default.store-shm", "default.store-wal"])
    }

    @Test func aSurvivingSupportFolderAlsoCountsAsPartOfTheDatabase() throws {
        let directory = try tempDirectory()
        let support = directory.appending(path: ".default_SUPPORT")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        if case .success = Database.open(url: directory.appending(path: "default.store")) {
            Issue.record("Opened an empty database beside a surviving support folder")
        }
    }

    @Test func aWhollyAbsentFamilyOpensAnEmptyDatabase() throws {
        let directory = try tempDirectory()
        switch Database.open(url: directory.appending(path: "default.store")) {
        case let .success(container): #expect(try container.mainContext.fetchCount(FetchDescriptor<Workout>()) == 0)
        case let .failure(failure): Issue.record("A new database didn't open: \(failure.details)")
        }
    }

    @Test func startFreshSkipsANameWhoseCompanionsSurvive() throws {
        let directory = try tempDirectory()
        let defaults = freshDefaults()
        let now = utc(2026, 12, 7, 15, 4, 5)
        try write("fresh-20261207-150405.store-wal", in: directory)
        #expect(DatabaseLocation.startFresh(now: now, defaults: defaults, directory: directory).lastPathComponent
                == "fresh-20261207-150405-2.store")
        try FileManager.default.createDirectory(at: directory.appending(path: ".fresh-20261207-150405-2_SUPPORT"), withIntermediateDirectories: true)
        #expect(DatabaseLocation.startFresh(now: now, defaults: defaults, directory: directory).lastPathComponent
                == "fresh-20261207-150405-3.store")
    }

    @Test func earlierStoresListsADatabaseWhoseMainFileIsGoneOncePerFamily() throws {
        let directory = try tempDirectory()
        let defaults = freshDefaults()
        defaults.set("fresh-20261207-150405.store", forKey: DatabaseLocation.activeKey)
        try write("default.store-wal", in: directory, created: utc(2026, 3, 1))
        try write("default.store-shm", in: directory, created: utc(2026, 3, 2))
        try write("fresh-20260601-000000.store", in: directory, created: utc(2026, 6, 1))
        try write("fresh-20260601-000000.store-wal", in: directory, created: utc(2026, 6, 5))
        try write("fresh-20261207-150405.store-wal", in: directory)   // the active store's own companion

        let earlier = DatabaseLocation.earlierStores(defaults: defaults, directory: directory)
        #expect(earlier.map { $0.url.lastPathComponent } == ["fresh-20260601-000000.store", "default.store"])
        #expect(earlier[0].date == utc(2026, 6, 1), "dated by the main file when it exists")
        #expect(earlier[1].date == utc(2026, 3, 2), "dated by the newest survivor when the main file is gone")
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "default.store").path(percentEncoded: false)))
    }

    @Test func sharingASurvivingFamilyArchivesWhateverExists() throws {
        let directory = try tempDirectory()
        try write("default.store-wal", in: directory)
        try write("default.store-shm", in: directory)
        let items = DatabaseFiles.items(for: directory.appending(path: "default.store"))
        let zip = try DatabaseFiles.archive(items)
        defer { try? FileManager.default.removeItem(at: zip.deletingLastPathComponent()) }
        #expect(FileManager.default.fileExists(atPath: zip.path(percentEncoded: false)))
    }

    @Test func aBrokenStoreIsLeftAloneWhenStartingFresh() throws {
        let directory = try tempDirectory()
        let broken = directory.appending(path: "default.store")
        var bytes = [UInt8](repeating: 0, count: 4096)
        for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        try Data(bytes).write(to: broken)
        let defaults = freshDefaults()

        switch Database.open(url: DatabaseLocation.activeStoreURL(defaults: defaults, directory: directory)) {
        case .success: Issue.record("A corrupt store opened")
        case .failure: break
        }
        let fresh = DatabaseLocation.startFresh(now: utc(2026, 12, 7, 15, 4, 5), defaults: defaults, directory: directory)
        switch Database.open(url: fresh) {
        case let .success(container): #expect(try container.mainContext.fetchCount(FetchDescriptor<Workout>()) == 0)
        case let .failure(failure): Issue.record("The fresh store didn't open: \(failure.details)")
        }
        #expect(try Data(contentsOf: broken) == Data(bytes), "the old file is byte-identical")
        #expect(DatabaseLocation.earlierStores(defaults: defaults, directory: directory).map { $0.url.lastPathComponent } == ["default.store"])
    }
}

// MARK: - Stable ids

@MainActor
@Suite("Stable ids")
struct StableIDTests {
    @Test func aNewSetKeepsItsRowIDAcrossTheFirstSave() throws {
        let container = try memoryContainer()
        let context = container.mainContext
        let workout = Workout(name: "W")
        context.insert(workout)
        let entry = WorkoutExercise(exerciseID: "back-squat", order: 0, restSeconds: 90)
        workout.exercises.append(entry)
        try context.save()
        let set = WorkoutSet(order: 0)
        entry.sets.append(set)
        let rowBefore = set.rowID
        let modelBefore = set.persistentModelID
        try context.save()
        #expect(set.rowID == rowBefore)
        // The bug this fixes: the model's own identifier changes when it is first saved.
        #expect(set.persistentModelID != modelBefore)
        #expect(set.uuid != nil)
    }

    @Test func aSetWithoutAUUIDFallsBackToItsModelID() throws {
        let container = try memoryContainer()
        let set = WorkoutSet(order: 0)
        container.mainContext.insert(set)
        set.uuid = nil
        #expect(set.rowID == AnyHashable(set.persistentModelID))
    }

    @Test func everyWayOfMakingSetsAssignsUUIDs() throws {
        let container = try memoryContainer()
        let context = container.mainContext
        let catalog = ExerciseCatalog()
        let session = WorkoutSession(context: context, catalog: catalog)

        // addSet
        let workout = Workout(name: "W")
        context.insert(workout)
        let entry = WorkoutExercise(exerciseID: "back-squat", order: 0, restSeconds: 90)
        workout.exercises.append(entry)
        let editor = WorkoutEditor(workout: workout, context: context, isLive: true)
        editor.addSet(to: entry)
        #expect(entry.sets.allSatisfy { $0.uuid != nil } && entry.sets.count == 1)

        // start(routine)
        let routine = Routine(name: "R")
        let planned = RoutineExercise(exerciseID: "deadlift", order: 0, restSeconds: 120)
        planned.sets = [RoutineSet(order: 0, weight: 100, reps: 5), RoutineSet(order: 1, weight: 110, reps: 3)]
        routine.exercises = [planned]
        context.insert(routine)
        session.start(routine)
        let started = try #require(session.workout)
        #expect(started.exercises.flatMap(\.sets).count == 2)
        #expect(started.exercises.flatMap(\.sets).allSatisfy { $0.uuid != nil })
        #expect(started.uuid != nil)

        // repeatWorkout needs the live one finished first (finishing drops unticked sets).
        for set in started.exercises.flatMap(\.sets) { set.completed = true }
        let past = try #require(session.finish(name: "R", notes: ""))
        session.repeatWorkout(past)
        let repeated = try #require(session.workout)
        #expect(repeated.persistentModelID != past.persistentModelID)
        let repeatedSets = repeated.exercises.flatMap(\.sets)
        #expect(repeatedSets.count == 2 && repeatedSets.allSatisfy { $0.uuid != nil })
        let pastIDs = Set(past.exercises.flatMap(\.sets).compactMap(\.uuid))
        #expect(pastIDs.isDisjoint(with: Set(repeatedSets.compactMap(\.uuid))))
    }

    @Test func csvImportAssignsUUIDs() throws {
        let container = try memoryContainer()
        let context = container.mainContext
        let csv = """
        Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE
        2025-03-04 18:01:12,"Push",1h 5m,"Bench Press (Barbell)",1,80,5,0,0,"","",8
        2025-03-04 18:01:12,"Push",1h 5m,"Bench Press (Barbell)",2,80,5,0,0,"","",8.5
        """
        let catalog = ExerciseCatalog()
        let result = try WorkoutImporter.parse(csv, unit: .kg)
        let mapping = Dictionary(uniqueKeysWithValues: result.exerciseNames.map { ($0, ExerciseMatcher.match($0, in: catalog.exercises)) })
        let outcome = ImportCommit.save(result, mapping: mapping, context: context, catalog: catalog)
        #expect(outcome.workouts == 1)
        let sets = try context.fetch(FetchDescriptor<WorkoutSet>())
        #expect(sets.count == 2 && sets.allSatisfy { $0.uuid != nil })
        #expect(try context.fetch(FetchDescriptor<Workout>()).allSatisfy { $0.uuid != nil })
    }

    @Test func aSnapshotKeepsTheSetsIdentity() {
        let set = WorkoutSet(order: 0, weight: 50, reps: 5)
        let id = set.uuid
        #expect(id != nil)
        #expect(WorkoutEditor.SetSnapshot(set, index: 0).make(order: 3).uuid == id)
        set.uuid = nil
        #expect(WorkoutEditor.SetSnapshot(set, index: 0).make(order: 0).uuid != nil)
    }

    @Test func editingAFinishedWorkoutKeepsEachSurvivingSetsUUID() throws {
        let container = try memoryContainer()
        let main = container.mainContext
        let workout = Workout(name: "Push", startedAt: utc(2026, 11, 30, 18))
        workout.endedAt = workout.startedAt.addingTimeInterval(3600)
        let entry = WorkoutExercise(exerciseID: "bench-press", order: 0, restSeconds: 90)
        entry.sets = [WorkoutSet(order: 0, weight: 100, reps: 5), WorkoutSet(order: 1, weight: 100, reps: 5), WorkoutSet(order: 2, weight: 90, reps: 5)]
        for s in entry.sets { s.completed = true }
        workout.exercises = [entry]
        main.insert(workout)
        try main.save()
        let workoutID = try #require(workout.uuid)
        let ids = entry.orderedSets.compactMap(\.uuid)
        #expect(ids.count == 3)

        let session = try #require(WorkoutEditSession(editing: workout, container: container))
        let copyEntry = try #require(session.workout.orderedExercises.first)
        session.editor.remove(copyEntry.orderedSets[1], from: copyEntry)
        try session.save(durationMinutes: 30)

        #expect(workout.uuid == workoutID)
        let remaining = try #require(workout.orderedExercises.first).orderedSets.compactMap(\.uuid)
        #expect(remaining == [ids[0], ids[2]])
    }
}

// MARK: - Health helpers

@MainActor
@Suite("Health sync helpers")
struct HealthHelperTests {
    @Test func syncIdentifierIsLowercasedAndPrefixed() {
        let id = UUID(uuidString: "ABCDEF12-3456-7890-ABCD-EF1234567890")!
        #expect(HealthSync.syncIdentifier(for: id) == "spotter-workout-abcdef12-3456-7890-abcd-ef1234567890")
    }

    @Test func syncVersionIncreasesWithTime() {
        let a = HealthSync.syncVersion(at: Date(timeIntervalSince1970: 1_000))
        let b = HealthSync.syncVersion(at: Date(timeIntervalSince1970: 1_000.001))
        let c = HealthSync.syncVersion(at: Date(timeIntervalSince1970: 2_000))
        #expect(a == 1_000_000)
        #expect(a < b && b < c)
    }

    @Test func metadataCarriesTheSyncKeysOnlyWithAUUID() {
        let id = UUID()
        let with = HealthSync.workoutMetadata(name: "Push", uuid: id, version: 42)
        #expect(with[HKMetadataKeyWorkoutBrandName] as? String == "Push")
        #expect(with[HKMetadataKeySyncIdentifier] as? String == HealthSync.syncIdentifier(for: id))
        #expect((with[HKMetadataKeySyncVersion] as? NSNumber)?.intValue == 42)
        let without = HealthSync.workoutMetadata(name: "Push", uuid: nil, version: 42)
        #expect(without[HKMetadataKeyWorkoutBrandName] as? String == "Push")
        #expect(without[HKMetadataKeySyncIdentifier] == nil && without[HKMetadataKeySyncVersion] == nil)
    }

    @Test func resaveKeepsTheOldCopyWhenItCantBeDeleted() {
        #expect(HealthSync.resaveStep(deletedOld: false) == .keepOldCopy)
        #expect(HealthSync.resaveStep(deletedOld: true) == .saveReplacement)
    }

    #if DEBUG
    // `depth(_:)` exists only in Debug builds.
    @Test func operationsForOneKeyRunInOrderAndDifferentKeysDontWait() async {
        // Deterministic: gates, not timing. Repeated to show it's stable.
        for _ in 0..<25 {
            let chains = OperationChains<Int>()
            let log = Counter()
            let entered = Gate(), hold = Gate()

            let first = Task { @MainActor in
                await chains.run(1) {
                    entered.open()
                    await hold.wait()
                    log.events.append("key1-first")
                    return 1
                }
            }
            await entered.wait()   // the first operation is now running and held

            let second = Task { @MainActor in
                await chains.run(1) { log.events.append("key1-second"); return 2 }
            }
            while chains.depth(1) < 2 { await Task.yield() }   // the second is queued behind the first

            let other = await chains.run(2) { log.events.append("key2"); return 3 }
            #expect(other == 3)
            #expect(log.events == ["key2"], "key 2 finished while key 1's first operation was held")
            #expect(chains.activeCount == 1)

            hold.open()
            let results = await (first.value, second.value)
            #expect(results == (1, 2))
            #expect(log.events == ["key2", "key1-first", "key1-second"])
            #expect(chains.activeCount == 0)
            #expect(chains.depth(1) == 0)
        }
    }
    #endif

    @Test func inFlightRejectsASecondBeginUntilEnded() {
        var flight = InFlight<Int>()
        let first = flight.begin(1)
        let second = flight.begin(1)
        let other = flight.begin(2)
        flight.end(1)
        let again = flight.begin(1)
        #expect(first && !second && other && again)
    }
}

// MARK: - Live Activity and rest alert

@MainActor
@Suite("Live Activity and rest alert")
struct LiveActivityTests {
    private func state(restEnd: Date?) -> WorkoutActivityAttributes.ContentState {
        .init(exercise: "Squat", setsDone: 1, restStart: restEnd?.addingTimeInterval(-90), restEnd: restEnd)
    }

    @Test func contentGoesStaleWhenTheRestEnds() {
        let end = Date(timeIntervalSince1970: 5_000)
        #expect(WorkoutActivity.content(state(restEnd: end)).staleDate == end)
        #expect(WorkoutActivity.content(state(restEnd: nil)).staleDate == nil)
    }

    @Test func isRestingNeedsAFutureEndAndAFreshActivity() {
        let now = Date(timeIntervalSince1970: 5_000)
        #expect(state(restEnd: now.addingTimeInterval(30)).isResting(now: now, isStale: false))
        #expect(!state(restEnd: now.addingTimeInterval(-1)).isResting(now: now, isStale: false))
        #expect(!state(restEnd: now.addingTimeInterval(30)).isResting(now: now, isStale: true))
        #expect(!state(restEnd: nil).isResting(now: now, isStale: false))
    }

    @Test func restOverOnlyAlertsWhenOnTime() {
        let end = Date(timeIntervalSince1970: 5_000)
        #expect(WorkoutSession.shouldAlertRestOver(end: end, now: end))
        #expect(WorkoutSession.shouldAlertRestOver(end: end, now: end.addingTimeInterval(1.9)))
        #expect(!WorkoutSession.shouldAlertRestOver(end: end, now: end.addingTimeInterval(2)))
        #expect(!WorkoutSession.shouldAlertRestOver(end: end, now: end.addingTimeInterval(60)))
    }
}

// MARK: - Widget week

@Suite("Widget week after a time-zone change")
struct WidgetWeekTests {
    let toronto = gregorian(zone: "America/Toronto")
    let vancouver = gregorian(zone: "America/Vancouver")

    private func local(_ calendar: Calendar, _ y: Int, _ m: Int, _ d: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    /// Written in Toronto on Wednesday 2 Dec 2026, trained Monday and Wednesday.
    private func writtenInToronto() -> WidgetSnapshot {
        let wednesday = local(toronto, 2026, 12, 2)
        let start = toronto.dateInterval(of: .weekOfYear, for: wednesday)!.start
        let week = (0..<7).map { WidgetSnapshot.Day(date: toronto.date(byAdding: .day, value: $0, to: start)!, trained: [0, 2].contains($0)) }
        return WidgetSnapshot(generated: wednesday, streak: 4, workoutsThisWeek: 2, volumeThisWeek: 9_000, unit: "kg", week: week,
                              last: .init(name: "W", date: wednesday, sets: 3, minutes: 30), upNext: nil,
                              activeWorkoutName: nil, activeSince: nil,
                              lastTrainedWeekStart: start,
                              weekKey: WidgetSnapshot.weekKey(for: wednesday, calendar: toronto))
    }

    @Test func flyingEastToWestMidWeekKeepsTheTotals() {
        let thursday = local(vancouver, 2026, 12, 3)
        let rolled = writtenInToronto().rolledOver(to: thursday, calendar: vancouver)
        #expect(rolled.workoutsThisWeek == 2)
        #expect(rolled.volumeThisWeek == 9_000)
        #expect(rolled.streak == 4)
        let monday = vancouver.dateInterval(of: .weekOfYear, for: thursday)!.start
        #expect(rolled.week.count == 7)
        for (i, day) in rolled.week.enumerated() {
            #expect(day.date == vancouver.date(byAdding: .day, value: i, to: monday))
            #expect(day.trained == [0, 2].contains(i))
        }
        #expect(vancouver.component(.day, from: rolled.week[0].date) == 30)
        #expect(vancouver.component(.hour, from: rolled.week[0].date) == 0)
        #expect(rolled.week.filter { vancouver.isDate($0.date, inSameDayAs: thursday) }.map(\.date) == [rolled.week[3].date])
    }

    @Test func sundayNightInVancouverIsStillThatWeek() {
        // 22:00 Sunday in Vancouver is already Monday in Toronto.
        let sunday = local(vancouver, 2026, 12, 6, 22)
        let rolled = writtenInToronto().rolledOver(to: sunday, calendar: vancouver)
        #expect(rolled.workoutsThisWeek == 2 && rolled.volumeThisWeek == 9_000 && rolled.streak == 4)
        #expect(rolled.week.map(\.trained) == [true, false, true, false, false, false, false])
    }

    @Test func theNextMondayStartsANewWeek() {
        let monday = local(vancouver, 2026, 12, 7)
        let rolled = writtenInToronto().rolledOver(to: monday, calendar: vancouver)
        #expect(rolled.workoutsThisWeek == 0 && rolled.volumeThisWeek == 0)
        #expect(rolled.week.allSatisfy { !$0.trained })
        #expect(rolled.weekKey == WidgetSnapshot.weekKey(for: monday, calendar: vancouver))
        #expect(vancouver.isDate(rolled.week[0].date, inSameDayAs: monday))
    }

    @Test func weekKeyRoundTripsAndOldFilesStillDecode() throws {
        let snapshot = writtenInToronto()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        #expect(try decoder.decode(WidgetSnapshot.self, from: data).weekKey == snapshot.weekKey)

        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "weekKey")
        let old = try JSONSerialization.data(withJSONObject: object)
        let decoded = try decoder.decode(WidgetSnapshot.self, from: old)
        #expect(decoded.weekKey == nil)
        #expect(decoded.workoutsThisWeek == 2)
    }

    @Test func weekKeyFormat() {
        #expect(WidgetSnapshot.weekKey(for: local(toronto, 2026, 12, 2), calendar: toronto) == "2026-W49")
    }
}

// MARK: - Design tokens and small helpers

@Suite("Contrast and defaults")
struct ContrastTests {
    private func luminance(_ hex: UInt32) -> Double {
        func channel(_ value: UInt32) -> Double {
            let c = Double(value) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel((hex >> 16) & 0xFF) + 0.7152 * channel((hex >> 8) & 0xFF) + 0.0722 * channel(hex & 0xFF)
    }

    private func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        let (high, low) = (max(luminance(a), luminance(b)), min(luminance(a), luminance(b)))
        return (high + 0.05) / (low + 0.05)
    }

    @Test func textColoursMeetFourPointFiveOnEverySurface() {
        let text: [(String, HexPair)] = [("ash", Palette.ash), ("signalText", Palette.signalText),
                                         ("positiveText", Palette.positiveText), ("chalk", Palette.chalk)]
        let surfaces: [(String, HexPair)] = [("ink", Palette.ink), ("iron", Palette.iron), ("steel", Palette.steel),
                                             ("raised", Palette.raised), ("stagePanel", Palette.stagePanel)]
        for (textName, foreground) in text {
            for (surfaceName, background) in surfaces {
                let light = ratio(foreground.light, background.light)
                let dark = ratio(foreground.dark, background.dark)
                #expect(light >= 4.5, "\(textName) on \(surfaceName), light: \(light)")
                #expect(dark >= 4.5, "\(textName) on \(surfaceName), dark: \(dark)")
            }
        }
    }

    @MainActor
    @Test func appearanceFollowsTheSystemByDefault() {
        #expect(AppearanceMode.defaultValue == .system)
    }

    @MainActor
    @Test func demoPlaybackTruthTable() {
        #expect(DemoPlayback.isPlaying(choice: nil, reduceMotion: false))
        #expect(!DemoPlayback.isPlaying(choice: nil, reduceMotion: true))
        #expect(DemoPlayback.isPlaying(choice: true, reduceMotion: true))
        #expect(!DemoPlayback.isPlaying(choice: false, reduceMotion: false))
        #expect(DemoPlayback.isPlaying(choice: true, reduceMotion: false))
        #expect(!DemoPlayback.isPlaying(choice: false, reduceMotion: true))
    }
}
