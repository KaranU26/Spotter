import Foundation
import Observation
import SwiftData
import UIKit
import UserNotifications

/// Owns the workout in progress and the rest timer.
/// The workout itself lives in SwiftData (endedAt == nil), so it survives the app being killed.
@MainActor
@Observable
final class WorkoutSession {
    private(set) var workout: Workout?
    /// Full-screen logger showing (true) or collapsed to the bar above the tab bar (false).
    var isExpanded = false
    /// Set right after saving, to show the summary.
    var justFinished: Workout?

    private(set) var restEnd: Date?
    private(set) var restTotal: TimeInterval = 0
    private var restTask: Task<Void, Never>?

    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
        let open = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt == nil }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        workout = try? context.fetch(open).first
        updateIdleTimer()
    }

    var isActive: Bool { workout != nil }

    // MARK: Starting

    func startEmpty() {
        begin(Workout(name: Self.defaultName()))
    }

    func start(_ routine: Routine) {
        let workout = Workout(name: routine.name)
        for (i, planned) in routine.orderedExercises.enumerated() {
            let entry = WorkoutExercise(exerciseID: planned.exerciseID, order: i, restSeconds: planned.restSeconds)
            entry.sets = planned.orderedSets.enumerated().map { j, s in
                WorkoutSet(order: j, kind: s.kind, weight: s.weight, reps: s.reps, seconds: s.seconds)
            }
            if entry.sets.isEmpty { entry.sets = [WorkoutSet(order: 0)] }
            workout.exercises.append(entry)
        }
        routine.lastStartedAt = .now
        begin(workout)
    }

    /// New workout with the same exercises and set targets as a past one.
    func repeatWorkout(_ old: Workout) {
        let workout = Workout(name: old.name)
        for (i, oldEntry) in old.orderedExercises.enumerated() {
            let entry = WorkoutExercise(exerciseID: oldEntry.exerciseID, order: i, restSeconds: oldEntry.restSeconds)
            entry.sets = oldEntry.orderedSets.enumerated().map { j, s in
                WorkoutSet(order: j, kind: s.kind, weight: s.weight, reps: s.reps, seconds: s.seconds)
            }
            workout.exercises.append(entry)
        }
        begin(workout)
    }

    private func begin(_ workout: Workout) {
        guard self.workout == nil else { return }
        context.insert(workout)
        try? context.save()
        self.workout = workout
        isExpanded = true
        updateIdleTimer()
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    static func defaultName(at date: Date = .now) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: "Morning Workout"
        case 12..<17: "Afternoon Workout"
        case 17..<22: "Evening Workout"
        default: "Night Workout"
        }
    }

    // MARK: Editing

    func add(_ exercises: [ExerciseInfo]) {
        guard let workout else { return }
        let restDefault = UserDefaults.standard.object(forKey: "defaultRest") as? Int ?? 90
        var order = (workout.exercises.map(\.order).max() ?? -1) + 1
        for info in exercises {
            let entry = WorkoutExercise(exerciseID: info.id, order: order, restSeconds: restDefault)
            let previous = Stats.previousSets(of: info.id, before: workout.startedAt, in: context)
            let count = max(previous.filter { $0.kind != .warmup }.count, 1)
            entry.sets = (0..<count).map { WorkoutSet(order: $0) }
            workout.exercises.append(entry)
            order += 1
        }
        try? context.save()
    }

    func addSet(to entry: WorkoutExercise) {
        let last = entry.orderedSets.last
        let set = WorkoutSet(order: (last?.order ?? -1) + 1, weight: last?.weight, reps: last?.reps, seconds: last?.seconds)
        entry.sets.append(set)
    }

    func remove(_ set: WorkoutSet, from entry: WorkoutExercise) {
        entry.sets.removeAll { $0 == set }
        context.delete(set)
        for (i, s) in entry.orderedSets.enumerated() { s.order = i }
    }

    func remove(_ entry: WorkoutExercise) {
        guard let workout else { return }
        workout.exercises.removeAll { $0 == entry }
        context.delete(entry)
        for (i, e) in workout.orderedExercises.enumerated() { e.order = i }
    }

    func move(_ entry: WorkoutExercise, by offset: Int) {
        guard let workout else { return }
        var list = workout.orderedExercises
        guard let i = list.firstIndex(of: entry), list.indices.contains(i + offset) else { return }
        list.swapAt(i, i + offset)
        for (k, e) in list.enumerated() { e.order = k }
    }

    func replace(_ entry: WorkoutExercise, with info: ExerciseInfo) {
        entry.exerciseID = info.id
        for set in entry.sets where !set.completed {
            set.weight = nil
            set.reps = nil
            set.seconds = nil
        }
    }

    /// Ticks a set. Empty fields are filled from the previous session (or the set above), like the grey hints show.
    func toggle(_ set: WorkoutSet, in entry: WorkoutExercise, previous: WorkoutSet?) {
        if set.completed {
            set.completed = false
            set.completedAt = nil
            return
        }
        let above = entry.orderedSets.last { $0.order < set.order && $0.completed }
        if set.weight == nil { set.weight = previous?.weight ?? above?.weight }
        if set.reps == nil { set.reps = previous?.reps ?? above?.reps }
        if set.seconds == nil { set.seconds = previous?.seconds ?? above?.seconds }
        set.completed = true
        set.completedAt = .now
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        try? context.save()
        if entry.restSeconds > 0 { startRest(seconds: entry.restSeconds) }
    }

    // MARK: Rest timer

    var restRemaining: TimeInterval { max((restEnd ?? .now).timeIntervalSinceNow, 0) }

    func startRest(seconds: Int) {
        restTotal = TimeInterval(seconds)
        scheduleRestEnd(Date.now.addingTimeInterval(restTotal))
    }

    func adjustRest(by seconds: Int) {
        guard let restEnd else { return }
        let end = restEnd.addingTimeInterval(TimeInterval(seconds))
        guard end > .now else { return skipRest() }
        restTotal = max(restTotal + TimeInterval(seconds), 1)
        scheduleRestEnd(end)
    }

    func skipRest() {
        restTask?.cancel()
        restEnd = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["rest"])
    }

    private func scheduleRestEnd(_ end: Date) {
        restTask?.cancel()
        restEnd = end
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["rest"])
        let content = UNMutableNotificationContent()
        content.title = "Rest over"
        content.body = "Time for your next set."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(end.timeIntervalSinceNow, 1), repeats: false)
        center.add(UNNotificationRequest(identifier: "rest", content: content, trigger: trigger))

        restTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(end.timeIntervalSinceNow, 0)))
            guard !Task.isCancelled, let self else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            self.restEnd = nil
        }
    }

    // MARK: Finishing

    var hasCompletedSets: Bool { !(workout?.completedSets.isEmpty ?? true) }

    /// Drops unticked sets and empty exercises, stamps the end time and returns the saved workout.
    @discardableResult
    func finish(name: String, notes: String) -> Workout? {
        guard let workout else { return nil }
        for entry in workout.exercises {
            for set in entry.sets where !set.completed {
                entry.sets.removeAll { $0 == set }
                context.delete(set)
            }
            for (i, s) in entry.orderedSets.enumerated() { s.order = i }
        }
        for entry in workout.exercises where entry.sets.isEmpty {
            workout.exercises.removeAll { $0 == entry }
            context.delete(entry)
        }
        for (i, e) in workout.orderedExercises.enumerated() { e.order = i }
        workout.name = name.trimmingCharacters(in: .whitespaces).isEmpty ? Self.defaultName(at: workout.startedAt) : name
        workout.notes = notes
        workout.endedAt = .now
        try? context.save()
        close()
        justFinished = workout
        return workout
    }

    func discard() {
        guard let workout else { return }
        context.delete(workout)
        try? context.save()
        close()
    }

    private func close() {
        skipRest()
        workout = nil
        isExpanded = false
        updateIdleTimer()
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = workout != nil
    }
}
