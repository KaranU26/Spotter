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

    /// Saves a finished workout as a strength-training session. Does nothing if already saved.
    func save(_ workout: Workout) async {
        guard isEnabled, workout.healthID == nil, let end = workout.endedAt else { return }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        do {
            try await builder.beginCollection(at: workout.startedAt)
            try await builder.addMetadata([HKMetadataKeyWorkoutBrandName: workout.name])
            try await builder.endCollection(at: end)
            if let saved = try await builder.finishWorkout() {
                workout.healthID = saved.uuid
            }
        } catch {
            print("⚠️ Couldn't save workout to Health: \(error)")
        }
    }

    func delete(healthID: UUID?) async {
        guard isEnabled, let healthID else { return }
        let predicate = HKQuery.predicateForObject(with: healthID)
        let descriptor = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [])
        do {
            for sample in try await descriptor.result(for: store) {
                try await store.delete(sample)
            }
        } catch {
            print("⚠️ Couldn't delete workout from Health: \(error)")
        }
    }

    /// After editing a finished workout: replace the copy in Health.
    func resave(_ workout: Workout) async {
        guard isEnabled, let old = workout.healthID else { return }
        await delete(healthID: old)
        workout.healthID = nil
        await save(workout)
    }

    /// Saves every finished workout not yet in Health. Returns how many were saved.
    func backfill(context: ModelContext) async -> Int {
        guard isEnabled else { return 0 }
        let pending = (try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil && $0.healthID == nil }))) ?? []
        for workout in pending { await save(workout) }
        context.saveOrLog()
        return pending.filter { $0.healthID != nil }.count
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
