import Foundation
import SwiftData

/// A logged workout. In progress while `endedAt` is nil (there is at most one of those).
@Model
final class Workout {
    var name: String
    var startedAt: Date
    var endedAt: Date?
    var notes: String = ""
    @Relationship(deleteRule: .cascade, inverse: \WorkoutExercise.workout)
    var exercises: [WorkoutExercise] = []

    init(name: String, startedAt: Date = .now) {
        self.name = name
        self.startedAt = startedAt
    }

    var orderedExercises: [WorkoutExercise] { exercises.sorted { $0.order < $1.order } }
    var isFinished: Bool { endedAt != nil }
    var duration: TimeInterval { (endedAt ?? .now).timeIntervalSince(startedAt) }

    var completedSets: [WorkoutSet] { exercises.flatMap(\.sets).filter(\.completed) }
    /// Sum of weight × reps over completed sets, in kg.
    var volume: Double { completedSets.reduce(0) { $0 + $1.volume } }
}

@Model
final class WorkoutExercise {
    /// Catalog id, e.g. "back-squat".
    var exerciseID: String
    var order: Int
    var notes: String = ""
    var restSeconds: Int = 90
    var workout: Workout?
    @Relationship(deleteRule: .cascade, inverse: \WorkoutSet.exercise)
    var sets: [WorkoutSet] = []

    init(exerciseID: String, order: Int, restSeconds: Int) {
        self.exerciseID = exerciseID
        self.order = order
        self.restSeconds = restSeconds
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
    /// Kilograms (added weight for weighted bodyweight exercises).
    var weight: Double?
    var reps: Int?
    var seconds: Int?
    var completed: Bool = false
    var completedAt: Date?
    var exercise: WorkoutExercise?

    init(order: Int, kind: SetKind = .normal, weight: Double? = nil, reps: Int? = nil, seconds: Int? = nil) {
        self.order = order
        self.kindRaw = kind.rawValue
        self.weight = weight
        self.reps = reps
        self.seconds = seconds
    }

    var kind: SetKind {
        get { SetKind(rawValue: kindRaw) ?? .normal }
        set { kindRaw = newValue.rawValue }
    }

    var volume: Double { (weight ?? 0) * Double(reps ?? 0) }

    /// Epley estimate. Nil without both weight and reps.
    var estimatedOneRepMax: Double? {
        guard let weight, let reps, weight > 0, reps > 0 else { return nil }
        return reps == 1 ? weight : weight * (1 + Double(reps) / 30)
    }
}

/// A saved plan that can be started as a workout.
@Model
final class Routine {
    var name: String
    var notes: String = ""
    var createdAt: Date = Date.now
    var lastStartedAt: Date?
    @Relationship(deleteRule: .cascade, inverse: \RoutineExercise.routine)
    var exercises: [RoutineExercise] = []

    init(name: String) {
        self.name = name
    }

    var orderedExercises: [RoutineExercise] { exercises.sorted { $0.order < $1.order } }
}

@Model
final class RoutineExercise {
    var exerciseID: String
    var order: Int
    var restSeconds: Int = 90
    var routine: Routine?
    @Relationship(deleteRule: .cascade, inverse: \RoutineSet.exercise)
    var sets: [RoutineSet] = []

    init(exerciseID: String, order: Int, restSeconds: Int) {
        self.exerciseID = exerciseID
        self.order = order
        self.restSeconds = restSeconds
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
    var exercise: RoutineExercise?

    init(order: Int, kind: SetKind = .normal, weight: Double? = nil, reps: Int? = nil, seconds: Int? = nil) {
        self.order = order
        self.kindRaw = kind.rawValue
        self.weight = weight
        self.reps = reps
        self.seconds = seconds
    }

    var kind: SetKind {
        get { SetKind(rawValue: kindRaw) ?? .normal }
        set { kindRaw = newValue.rawValue }
    }
}

enum AppSchema {
    static let models: [any PersistentModel.Type] = [
        Workout.self, WorkoutExercise.self, WorkoutSet.self,
        Routine.self, RoutineExercise.self, RoutineSet.self,
    ]
}
