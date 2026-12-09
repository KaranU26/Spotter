import Foundation
import HealthKit
import SwiftData

/// Apple Health: saves finished workouts and weigh-ins logged in Lift, and reads body weight
/// written by other apps (smart scales, the Health app). Everything is off until the user turns it on.
@MainActor
final class HealthSync {
    static let shared = HealthSync()
    static let enabledKey = "healthEnabled"
    private static let importedUntilKey = "healthWeightImportedUntil"

    private let store = HKHealthStore()

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }
    var isEnabled: Bool { isAvailable && UserDefaults.standard.bool(forKey: Self.enabledKey) }

    private var bodyMass: HKQuantityType { HKQuantityType(.bodyMass) }

    /// Shows Health's permission sheet. Returns false if Health isn't available or the request failed;
    /// iOS never says whether reading was allowed, so a "true" can still mean no data comes back.
    func requestAuthorization() async -> Bool {
        guard isAvailable else { return false }
        do {
            try await store.requestAuthorization(toShare: [HKObjectType.workoutType(), bodyMass], read: [bodyMass])
            return true
        } catch {
            print("⚠️ Health authorization failed: \(error)")
            return false
        }
    }

    // MARK: Workouts

    // MARK: Pure helpers

    /// Health's identity for a workout: saving the same identifier again replaces the older copy (by version).
    nonisolated static func syncIdentifier(for workoutUUID: UUID) -> String {
        "spotter-workout-\(workoutUUID.uuidString.lowercased())"
    }

    /// Later saves carry a higher version, so Health replaces the earlier copy instead of keeping both.
    nonisolated static func syncVersion(at date: Date) -> Int {
        Int(date.timeIntervalSince1970 * 1000)
    }

    nonisolated static func workoutMetadata(name: String, uuid: UUID?, version: Int) -> [String: Any] {
        var metadata: [String: Any] = [HKMetadataKeyWorkoutBrandName: name]
        if let uuid {
            metadata[HKMetadataKeySyncIdentifier] = syncIdentifier(for: uuid)
            metadata[HKMetadataKeySyncVersion] = NSNumber(value: version)
        }
        return metadata
    }

    private var saving = InFlight<PersistentIdentifier>()
    /// Health operations for one workout run one after another, so an edit made during the first save is applied
    /// after that save finishes instead of being lost.
    private let chains = OperationChains<PersistentIdentifier>()

    /// Still in the store: a workout can be deleted while Health is working.
    private func isAttached(_ workout: Workout) -> Bool { !workout.isDeleted && workout.modelContext != nil }

    // MARK: Workouts

    /// Saves a finished workout as a strength-training session. Does nothing if already saved. Returns whether a new
    /// Health copy was saved and recorded on the workout.
    @discardableResult
    func save(_ workout: Workout) async -> Bool {
        guard isEnabled, isAttached(workout) else { return false }
        return await chains.run(workout.persistentModelID) { [self] in await performSave(workout) }
    }

    private func performSave(_ workout: Workout) async -> Bool {
        guard isEnabled, isAttached(workout), workout.healthID == nil, let end = workout.endedAt else { return false }
        let key = workout.persistentModelID
        guard saving.begin(key) else { return false }
        defer { saving.end(key) }
        // Read everything off the model now: the workout can be deleted while Health is working.
        let (name, started, uuid) = (workout.name, workout.startedAt, workout.uuid)
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        let metadata = Self.workoutMetadata(name: name, uuid: uuid, version: Self.syncVersion(at: .now))
        do {
            try await builder.beginCollection(at: started)
            try await builder.addMetadata(metadata)
            try await builder.endCollection(at: end)
            guard let saved = try await builder.finishWorkout() else { return false }
            guard isAttached(workout) else {
                // Deleted while saving: take the new sample back out, even if sync was switched off meanwhile.
                do { try await store.delete(saved) } catch { print("⚠️ Couldn't remove the orphaned Health workout: \(error)") }
                return false
            }
            workout.healthID = saved.uuid
            // Persist the Health ID now, so a kill before the next autosave can't lead to a second copy.
            if let context = workout.modelContext, context.autosaveEnabled { context.saveOrLog() }
            return true
        } catch {
            print("⚠️ Couldn't save workout to Health: \(error)")
            return false
        }
    }

    /// Deletes workouts in Health that match the Health UUID or the sync identifier (either may be nil).
    /// True when the delete succeeded or nothing matched; false on an error.
    @discardableResult
    func delete(healthID: UUID?, syncIdentifier: String?) async -> Bool {
        guard isEnabled else { return true }
        var predicates: [HKSamplePredicate<HKWorkout>] = []
        if let healthID { predicates.append(.workout(HKQuery.predicateForObject(with: healthID))) }
        if let syncIdentifier {
            predicates.append(.workout(HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier,
                                                                   allowedValues: [syncIdentifier])))
        }
        guard !predicates.isEmpty else { return true }
        let descriptor = HKSampleQueryDescriptor(predicates: predicates, sortDescriptors: [])
        do {
            for sample in try await descriptor.result(for: store) {
                try await store.delete(sample)
            }
            return true
        } catch {
            print("⚠️ Couldn't delete workout from Health: \(error)")
            return false
        }
    }

    /// Removes a deleted workout's Health copy, after any save still under way for it. `key` is the workout's
    /// `persistentModelID`, `healthID` and `syncIdentifier` what it had when it was deleted.
    func deleteWorkout(key: PersistentIdentifier, healthID: UUID?, syncIdentifier: String?) async {
        await chains.run(key) { [self] in _ = await delete(healthID: healthID, syncIdentifier: syncIdentifier) }
    }

    /// What to do after trying to delete the old Health copy of an edited workout.
    enum ResaveStep: Equatable { case saveReplacement, keepOldCopy }

    nonisolated static func resaveStep(deletedOld: Bool) -> ResaveStep { deletedOld ? .saveReplacement : .keepOldCopy }

    /// After editing a finished workout: replace the copy in Health. It runs after any save already under way for the
    /// workout (so that save's copy is the one replaced) and saves the latest values. If the old copy can't be
    /// deleted it is kept (and its Health ID with it) and no second copy is saved; the next edit tries again.
    func resave(_ workout: Workout) async {
        guard isEnabled, isAttached(workout) else { return }
        await chains.run(workout.persistentModelID) { [self] in await performResave(workout) }
    }

    private func performResave(_ workout: Workout) async {
        guard isEnabled, isAttached(workout), let old = workout.healthID else { return }
        let deleted = await delete(healthID: old, syncIdentifier: nil)
        guard isAttached(workout) else { return }
        switch Self.resaveStep(deletedOld: deleted) {
        case .keepOldCopy:
            print("⚠️ Keeping the old Health copy of \(workout.name): it couldn't be deleted.")
        case .saveReplacement:
            workout.healthID = nil
            _ = await performSave(workout)
        }
    }

    /// Saves every finished workout not yet in Health. Returns how many were saved.
    func backfill(context: ModelContext) async -> Int {
        guard isEnabled else { return 0 }
        let pending = (try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil && $0.healthID == nil }))) ?? []
        var saved = 0
        for workout in pending {
            guard isAttached(workout) else { continue }
            if await save(workout) { saved += 1 }
        }
        context.saveOrLog()
        return saved
    }

    // MARK: Body weight

    func save(_ measurement: BodyMeasurement) async {
        guard isEnabled, measurement.kind == .weight, !measurement.fromHealth else { return }
        let sample = HKQuantitySample(type: bodyMass, quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: measurement.value),
                                      start: measurement.date, end: measurement.date,
                                      metadata: [HKMetadataKeySyncIdentifier: measurement.healthSyncID, HKMetadataKeySyncVersion: 1])
        do {
            try await store.save(sample)
        } catch {
            print("⚠️ Couldn't save weight to Health: \(error)")
        }
    }

    /// Removes a weigh-in Lift wrote (identified by `BodyMeasurement.healthSyncID`).
    func deleteWeight(syncID: String) async {
        guard isEnabled else { return }
        let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [syncID])
        let descriptor = HKSampleQueryDescriptor(predicates: [.quantitySample(type: bodyMass, predicate: predicate)], sortDescriptors: [])
        do {
            for sample in try await descriptor.result(for: store) { try await store.delete(sample) }
        } catch {
            print("⚠️ Couldn't delete weight from Health: \(error)")
        }
    }

    /// Imports weigh-ins other apps wrote since the last import (the past year the first time).
    /// Returns how many were added.
    @discardableResult
    func importBodyWeights(context: ModelContext) async -> Int {
        guard isEnabled else { return 0 }
        let since = (UserDefaults.standard.object(forKey: Self.importedUntilKey) as? Date)
            ?? Calendar.current.date(byAdding: .year, value: -1, to: .now) ?? .distantPast
        let notMine = NSCompoundPredicate(notPredicateWithSubpredicate: HKQuery.predicateForObjects(from: HKSource.default()))
        let recent = HKQuery.predicateForSamples(withStart: since, end: nil)
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [notMine, recent])
        let descriptor = HKSampleQueryDescriptor(predicates: [.quantitySample(type: bodyMass, predicate: predicate)],
                                                 sortDescriptors: [SortDescriptor(\.startDate)])
        do {
            let samples = try await descriptor.result(for: store)
            let weight = MeasurementKind.weight.rawValue
            let existing = (try? context.fetch(FetchDescriptor<BodyMeasurement>(predicate: #Predicate { $0.kindRaw == weight }))) ?? []
            var added = 0
            for sample in samples {
                let kg = sample.quantity.doubleValue(for: .gramUnit(with: .kilo))
                let duplicate = existing.contains { abs($0.date.timeIntervalSince(sample.startDate)) < 120 && abs($0.value - kg) < 0.05 }
                guard !duplicate else { continue }
                context.insert(BodyMeasurement(date: sample.startDate, kind: .weight, value: kg, fromHealth: true))
                added += 1
            }
            UserDefaults.standard.set(Date.now, forKey: Self.importedUntilKey)
            if added > 0 {
                context.saveOrLog()
                BodyWeight.sync(context)
            }
            return added
        } catch {
            print("⚠️ Couldn't read weight from Health: \(error)")
            return 0
        }
    }
}

/// Keys with an operation under way, so a second request for the same key is ignored.
@MainActor
struct InFlight<Key: Hashable> {
    private var keys: Set<Key> = []

    /// False if `key` is already in flight.
    mutating func begin(_ key: Key) -> Bool { keys.insert(key).inserted }

    mutating func end(_ key: Key) { keys.remove(key) }
}

/// Runs async operations for the same key one after another; different keys don't wait on each other.
@MainActor
final class OperationChains<Key: Hashable> {
    private var tails: [Key: (id: UUID, task: Task<Void, Never>)] = [:]

    #if DEBUG
    private var depths: [Key: Int] = [:]

    /// Operations for `key` queued or running. Only the ordering test needs it, so it isn't compiled into Release.
    func depth(_ key: Key) -> Int { depths[key] ?? 0 }
    #endif

    /// Keys with operations still queued or running.
    var activeCount: Int { tails.count }

    func run<T: Sendable>(_ key: Key, _ operation: @escaping @MainActor () async -> T) async -> T {
        let previous = tails[key]?.task
        let id = UUID()
        #if DEBUG
        depths[key, default: 0] += 1
        defer {
            depths[key, default: 1] -= 1
            if depths[key] == 0 { depths[key] = nil }
        }
        #endif
        let work = Task { @MainActor () -> T in
            await previous?.value
            return await operation()
        }
        tails[key] = (id, Task { @MainActor in _ = await work.value })
        let result = await work.value
        // Only the last operation clears the entry; an earlier one finishing must not drop a later one's tail.
        if tails[key]?.id == id { tails[key] = nil }
        return result
    }
}
