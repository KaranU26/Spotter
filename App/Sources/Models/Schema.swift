import Foundation
import SwiftData

// SchemaV1 is copied from commit a99a320 (the models as first shipped, before versioning). Do not edit it:
// `Tests/Fixtures/V1Store` is a real store written by exactly these models. To change the models, add SchemaV3 with
// new frozen copies of V2 and a migration stage.
enum SchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [Workout.self, WorkoutExercise.self, WorkoutSet.self, Routine.self, RoutineExercise.self, RoutineSet.self,
         CustomExercise.self, BodyMeasurement.self, ProgressPhoto.self]
    }

    @Model
    final class Workout {
        var name: String
        var startedAt: Date
        var endedAt: Date?
        var notes: String = ""
        var healthID: UUID?
        var routineID: UUID?
        @Relationship(deleteRule: .cascade, inverse: \WorkoutExercise.workout)
        var exercises: [WorkoutExercise] = []

        init(name: String, startedAt: Date = .now) {
            self.name = name
            self.startedAt = startedAt
        }
    }

    @Model
    final class WorkoutExercise {
        var exerciseID: String
        var order: Int
        var notes: String = ""
        var restSeconds: Int = 90
        var supersetGroup: Int?
        var workout: Workout?
        @Relationship(deleteRule: .cascade, inverse: \WorkoutSet.exercise)
        var sets: [WorkoutSet] = []

        init(exerciseID: String, order: Int, restSeconds: Int, supersetGroup: Int? = nil) {
            self.exerciseID = exerciseID
            self.order = order
            self.restSeconds = restSeconds
            self.supersetGroup = supersetGroup
        }
    }

    @Model
    final class WorkoutSet {
        var order: Int
        var kindRaw: String = "normal"
        var weight: Double?
        var reps: Int?
        var seconds: Int?
        var distance: Double?
        var rpe: Double?
        var completed: Bool = false
        var completedAt: Date?
        var exercise: WorkoutExercise?

        init(order: Int) {
            self.order = order
        }
    }

    @Model
    final class Routine {
        var name: String
        var notes: String = ""
        var createdAt: Date = Date.now
        var lastStartedAt: Date?
        var folder: String?
        var uuid: UUID?
        var order: Int = 0
        @Relationship(deleteRule: .cascade, inverse: \RoutineExercise.routine)
        var exercises: [RoutineExercise] = []

        init(name: String) {
            self.name = name
        }
    }

    @Model
    final class RoutineExercise {
        var exerciseID: String
        var order: Int
        var restSeconds: Int = 90
        var supersetGroup: Int?
        var routine: Routine?
        @Relationship(deleteRule: .cascade, inverse: \RoutineSet.exercise)
        var sets: [RoutineSet] = []

        init(exerciseID: String, order: Int, restSeconds: Int, supersetGroup: Int? = nil) {
            self.exerciseID = exerciseID
            self.order = order
            self.restSeconds = restSeconds
            self.supersetGroup = supersetGroup
        }
    }

    @Model
    final class RoutineSet {
        var order: Int
        var kindRaw: String = "normal"
        var weight: Double?
        var reps: Int?
        var seconds: Int?
        var distance: Double?
        var exercise: RoutineExercise?

        init(order: Int) {
            self.order = order
        }
    }

    @Model
    final class CustomExercise {
        var id: String
        var name: String
        var equipment: String
        var muscle: String
        var secondary: [String] = []
        var trackingRaw: String
        var animationID: String?
        var notes: String = ""
        var createdAt: Date = Date.now
        var isArchived: Bool = false

        init(id: String, name: String, equipment: String, muscle: String, trackingRaw: String) {
            self.id = id
            self.name = name
            self.equipment = equipment
            self.muscle = muscle
            self.trackingRaw = trackingRaw
        }
    }

    @Model
    final class BodyMeasurement {
        var date: Date
        var kindRaw: String
        var value: Double
        var fromHealth: Bool = false

        init(date: Date, kindRaw: String, value: Double) {
            self.date = date
            self.kindRaw = kindRaw
            self.value = value
        }
    }

    @Model
    final class ProgressPhoto {
        var date: Date
        var note: String = ""
        @Attribute(.externalStorage) var imageData: Data

        init(date: Date, imageData: Data) {
            self.date = date
            self.imageData = imageData
        }
    }
}

/// Current models (the top-level classes in Records.swift and Body.swift).
enum SchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    static var models: [any PersistentModel.Type] { AppSchema.models }
}

enum AppMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self] }
    static var stages: [MigrationStage] { [.lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self)] }
}

@MainActor
enum StableIDs {
    /// Gives every Workout and WorkoutSet without a uuid a new one, then saves. Returns how many were assigned.
    /// Idempotent. On a save failure it logs and leaves the in-memory values (autosave retries).
    @discardableResult
    static func backfill(_ context: ModelContext) -> Int {
        var assigned = 0
        if let workouts = try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.uuid == nil })) {
            for workout in workouts { workout.uuid = UUID(); assigned += 1 }
        }
        if let sets = try? context.fetch(FetchDescriptor<WorkoutSet>(predicate: #Predicate { $0.uuid == nil })) {
            for set in sets { set.uuid = UUID(); assigned += 1 }
        }
        if assigned > 0 { context.saveOrLog() }
        return assigned
    }
}
