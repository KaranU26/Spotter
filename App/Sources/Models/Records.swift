import Foundation
import SwiftData

// The models are versioned in Schema.swift: every change to a stored property needs a new schema version (a frozen
// copy of the previous models plus a migration stage). Properties added later are optional or have a default.

/// A logged workout. In progress while `endedAt` is nil (there is at most one of those).
@Model
final class Workout {
    var name: String
    var startedAt: Date
    var endedAt: Date?
    var notes: String = ""
    /// UUID of the matching workout in Apple Health, once saved there.
    var healthID: UUID?
    /// The routine this workout was started from; stamped as done only when the workout is finished.
    var routineID: UUID?
    /// Stable identity (Health sync identifier, rows). Set in init; older rows are backfilled at launch.
    var uuid: UUID?
    @Relationship(deleteRule: .cascade, inverse: \WorkoutExercise.workout)
    var exercises: [WorkoutExercise] = []

    init(name: String, startedAt: Date = .now) {
        self.name = name
        self.startedAt = startedAt
        self.uuid = UUID()
    }

    var orderedExercises: [WorkoutExercise] { exercises.sorted { $0.order < $1.order } }
    var isFinished: Bool { endedAt != nil }
    var duration: TimeInterval { (endedAt ?? .now).timeIntervalSince(startedAt) }

    var completedSets: [WorkoutSet] { exercises.flatMap(\.sets).filter(\.completed) }

    /// Total load moved over completed sets, in kg. Bodyweight exercises count `bodyweight`
    /// (plus added weight, minus assistance) when it's known.
    @MainActor func volume(_ catalog: ExerciseCatalog, bodyweight: Double) -> Double {
        exercises.reduce(0) { total, entry in
            let tracking = catalog[entry.exerciseID]?.tracking ?? .weightReps
            return total + entry.sets.filter(\.completed).reduce(0) { $0 + $1.volume(tracking: tracking, bodyweight: bodyweight) }
        }
    }
}

@Model
final class WorkoutExercise {
    /// Catalog id, e.g. "back-squat", or "custom-…" for a user-made exercise.
    var exerciseID: String
    var order: Int
    var notes: String = ""
    var restSeconds: Int = 90
    /// Exercises sharing a group number (and sitting next to each other) form a superset.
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

    var orderedSets: [WorkoutSet] { sets.sorted { $0.order < $1.order } }
}

enum SetKind: String, CaseIterable, Codable {
    case normal, warmup, drop, failure

    var label: String {
        switch self {
        case .normal: "Normal"
        case .warmup: "Warm-up"
        case .drop: "Drop set"
        case .failure: "Failure"
        }
    }

    /// What it means, for the set type picker.
    var explanation: String {
        switch self {
        case .normal: "Counts toward volume and records"
        case .warmup: "Lighter prep, left out of records"
        case .drop: "Drop the weight and keep going"
        case .failure: "Taken until no more reps"
        }
    }

    /// Letter shown instead of the set number.
    var badge: String? {
        switch self {
        case .normal: nil
        case .warmup: "W"
        case .drop: "D"
        case .failure: "F"
        }
    }
}

@Model
final class WorkoutSet {
    var order: Int
    var kindRaw: String = SetKind.normal.rawValue
    /// Kilograms. Added weight for weighted bodyweight exercises, assistance for assisted ones.
    var weight: Double?
    var reps: Int?
    var seconds: Int?
    /// Metres, for distance exercises.
    var distance: Double?
    /// Rate of perceived exertion, 6–10 in half steps.
    var rpe: Double?
    var completed: Bool = false
    var completedAt: Date?
    /// Stable identity (rows, keypad fields, rest-timer row). Set in init; older rows are backfilled at launch.
    var uuid: UUID?
    var exercise: WorkoutExercise?

    init(order: Int, kind: SetKind = .normal, weight: Double? = nil, reps: Int? = nil, seconds: Int? = nil,
         distance: Double? = nil, rpe: Double? = nil) {
        self.order = order
        self.uuid = UUID()
        self.kindRaw = kind.rawValue
        self.weight = weight
        self.reps = reps
        self.seconds = seconds
        self.distance = distance
        self.rpe = rpe
    }

    var kind: SetKind {
        get { SetKind(rawValue: kindRaw) ?? .normal }
        set { kindRaw = newValue.rawValue }
    }

    /// Identity for list rows, keypad fields and the rest-timer row. Unlike `persistentModelID`, it doesn't change
    /// when a new set is first saved. Falls back to `persistentModelID` only for a row not yet backfilled.
    var rowID: AnyHashable { uuid.map { AnyHashable($0) } ?? AnyHashable(persistentModelID) }

    /// Weight on the bar × reps. Used for "best set" records.
    var volume: Double { (weight ?? 0) * Double(reps ?? 0) }

    func volume(tracking: Tracking, bodyweight: Double) -> Double {
        let reps = Double(self.reps ?? 0)
        switch tracking {
        case .weightReps: return (weight ?? 0) * reps
        case .reps: return bodyweight * reps
        case .weightedReps: return (bodyweight + (weight ?? 0)) * reps
        case .assistedReps: return max(bodyweight - (weight ?? 0), 0) * reps
        case .duration, .distanceDuration: return 0
        }
    }

    /// Epley estimate. Nil without both weight and reps.
    var estimatedOneRepMax: Double? {
        guard let weight, let reps, weight > 0, reps > 0 else { return nil }
        return reps == 1 ? weight : weight * (1 + Double(reps) / 30)
    }
}

extension WorkoutSet {
    /// Still part of a workout: not deleted, and its exercise not removed from the workout.
    var isAttached: Bool {
        guard !isDeleted, modelContext != nil, let exercise, !exercise.isDeleted, exercise.workout != nil else { return false }
        return true
    }
}

/// A saved plan that can be started as a workout.
@Model
final class Routine {
    var name: String
    var notes: String = ""
    var createdAt: Date = Date.now
    var lastStartedAt: Date?
    /// Folder name; nil is "My Routines".
    var folder: String?
    /// Stable id for widgets and Siri. Assigned on first use (see `stableID()`).
    var uuid: UUID?
    /// Position within its folder.
    var order: Int = 0
    @Relationship(deleteRule: .cascade, inverse: \RoutineExercise.routine)
    var exercises: [RoutineExercise] = []

    init(name: String) {
        self.name = name
    }

    var orderedExercises: [RoutineExercise] { exercises.sorted { $0.order < $1.order } }

    func stableID() -> UUID {
        if let uuid { return uuid }
        let new = UUID()
        uuid = new
        return new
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

    var orderedSets: [RoutineSet] { sets.sorted { $0.order < $1.order } }
}

@Model
final class RoutineSet {
    var order: Int
    var kindRaw: String = SetKind.normal.rawValue
    var weight: Double?
    var reps: Int?
    var seconds: Int?
    var distance: Double?
    var exercise: RoutineExercise?

    init(order: Int, kind: SetKind = .normal, weight: Double? = nil, reps: Int? = nil, seconds: Int? = nil, distance: Double? = nil) {
        self.order = order
        self.kindRaw = kind.rawValue
        self.weight = weight
        self.reps = reps
        self.seconds = seconds
        self.distance = distance
    }

    var kind: SetKind {
        get { SetKind(rawValue: kindRaw) ?? .normal }
        set { kindRaw = newValue.rawValue }
    }
}

/// An exercise the user made. It borrows the animation of a built-in exercise, or has none.
@Model
final class CustomExercise {
    /// "custom-<uuid>", used as the exercise id in workouts and routines.
    var id: String
    var name: String
    var equipment: String
    var muscle: String
    var secondary: [String] = []
    var trackingRaw: String
    /// Built-in exercise whose animation to show.
    var animationID: String?
    var notes: String = ""
    var createdAt: Date = Date.now
    /// Hidden from the library and picker, but still resolved by history and routines.
    var isArchived: Bool = false

    init(name: String, equipment: String, muscle: String, tracking: Tracking, animationID: String?) {
        self.id = "custom-\(UUID().uuidString.lowercased())"
        self.name = name
        self.equipment = equipment
        self.muscle = muscle
        self.trackingRaw = tracking.rawValue
        self.animationID = animationID
    }

    var tracking: Tracking {
        get { Tracking(rawValue: trackingRaw) ?? .weightReps }
        set { trackingRaw = newValue.rawValue }
    }
}

nonisolated enum AppSchema {
    static let models: [any PersistentModel.Type] = [
        Workout.self, WorkoutExercise.self, WorkoutSet.self,
        Routine.self, RoutineExercise.self, RoutineSet.self,
        CustomExercise.self,
        BodyMeasurement.self, ProgressPhoto.self,
    ]
}

/// Superset helpers shared by workouts and routines.
enum Superset {
    static let colors: [String] = ["A", "B", "C", "D", "E", "F"]

    /// Letter for each group number in the order groups first appear.
    static func letters(for groups: [Int?]) -> [Int: String] {
        var letters: [Int: String] = [:]
        for group in groups.compactMap({ $0 }) where letters[group] == nil {
            let i = letters.count
            letters[group] = i < colors.count ? colors[i] : "\(i + 1)"
        }
        return letters
    }
}

extension ModelContext {
    /// Saves and reports failures instead of swallowing them.
    func saveOrLog(_ file: String = #fileID, _ line: Int = #line) {
        do {
            try save()
        } catch {
            print("⚠️ Save failed at \(file):\(line): \(error)")
        }
    }
}
