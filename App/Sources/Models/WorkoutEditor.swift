import Foundation
import SwiftData
import UIKit

/// Every change you can make to a workout's exercises and sets, used both while logging live
/// and when fixing a finished workout.
@MainActor
final class WorkoutEditor {
    let workout: Workout
    let context: ModelContext
    /// Live logging, or editing a finished workout (where new sets start ticked).
    let isLive: Bool

    init(workout: Workout, context: ModelContext, isLive: Bool) {
        self.workout = workout
        self.context = context
        self.isLive = isLive
    }

    // MARK: Exercises

    func add(_ exercises: [ExerciseInfo]) {
        let restDefault = UserDefaults.standard.object(forKey: "defaultRest") as? Int ?? 90
        var order = (workout.exercises.map(\.order).max() ?? -1) + 1
        for info in exercises {
            let entry = WorkoutExercise(exerciseID: info.id, order: order, restSeconds: restDefault)
            let previous = Stats.previousSets(of: info.id, before: workout.startedAt, in: context)
            let count = max(previous.filter { $0.kind != .warmup }.count, 1)
            entry.sets = (0..<count).map {
                let set = WorkoutSet(order: $0)
                set.completed = !isLive
                return set
            }
            workout.exercises.append(entry)
            order += 1
        }
    }

    func remove(_ entry: WorkoutExercise) {
        workout.exercises.removeAll { $0 == entry }
        context.delete(entry)
        renumberExercises()
        normalizeSupersets()
    }

    func move(_ entry: WorkoutExercise, by offset: Int) {
        var list = workout.orderedExercises
        guard let i = list.firstIndex(of: entry), list.indices.contains(i + offset) else { return }
        list.swapAt(i, i + offset)
        reorder(list)
    }

    /// Applies a new order (from the reorder sheet). Supersets split up by the move are dissolved.
    func reorder(_ entries: [WorkoutExercise]) {
        for (i, e) in entries.enumerated() { e.order = i }
        normalizeSupersets()
    }

    func replace(_ entry: WorkoutExercise, with info: ExerciseInfo) {
        entry.exerciseID = info.id
        for set in entry.sets where !set.completed || !isLive {
            set.weight = nil
            set.reps = nil
            set.seconds = nil
            set.distance = nil
        }
    }

    // MARK: Sets

    func addSet(to entry: WorkoutExercise) {
        let last = entry.orderedSets.last
        let set = WorkoutSet(order: (last?.order ?? -1) + 1, weight: last?.weight, reps: last?.reps,
                             seconds: last?.seconds, distance: last?.distance)
        set.completed = !isLive
        entry.sets.append(set)
    }

    func remove(_ set: WorkoutSet, from entry: WorkoutExercise) {
        entry.sets.removeAll { $0 == set }
        context.delete(set)
        renumberSets(entry)
    }

    func moveSets(in entry: WorkoutExercise, from source: IndexSet, to destination: Int) {
        var sets = entry.orderedSets
        sets.move(fromOffsets: source, toOffset: destination)
        for (i, s) in sets.enumerated() { s.order = i }
    }

    /// Ticks or unticks a set. When ticking, empty fields are filled from the previous session
    /// (or the set above), matching the grey hints. Returns whether the set is now complete.
    @discardableResult
    func toggle(_ set: WorkoutSet, in entry: WorkoutExercise, previous: WorkoutSet?) -> Bool {
        if set.completed {
            set.completed = false
            set.completedAt = nil
            return false
        }
        let above = entry.orderedSets.last { $0.order < set.order && $0.completed }
        if set.weight == nil { set.weight = previous?.weight ?? above?.weight }
        if set.reps == nil { set.reps = previous?.reps ?? above?.reps }
        if set.seconds == nil { set.seconds = previous?.seconds ?? above?.seconds }
        if set.distance == nil { set.distance = previous?.distance ?? above?.distance }
        set.completed = true
        set.completedAt = .now
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        return true
    }

    /// Inserts warm-up sets before the working sets.
    func addWarmups(to entry: WorkoutExercise, _ warmups: [(weight: Double, reps: Int)]) {
        guard !warmups.isEmpty else { return }
        for set in entry.sets { set.order += warmups.count }
        for (i, w) in warmups.enumerated() {
            let set = WorkoutSet(order: i, kind: .warmup, weight: w.weight, reps: w.reps)
            set.completed = !isLive
            entry.sets.append(set)
        }
    }

    // MARK: Supersets

    /// Puts `b` in a superset with `a` (joining `a`'s superset if it has one) and moves it right after.
    func superset(_ a: WorkoutExercise, with b: WorkoutExercise) {
        guard a != b else { return }
        let group = a.supersetGroup ?? b.supersetGroup ?? ((workout.exercises.compactMap(\.supersetGroup).max() ?? 0) + 1)
        a.supersetGroup = group
        b.supersetGroup = group
        var list = workout.orderedExercises.filter { $0 != b }
        let lastMember = list.lastIndex { $0.supersetGroup == group } ?? list.firstIndex(of: a) ?? list.count - 1
        list.insert(b, at: lastMember + 1)
        reorder(list)
    }

    func removeFromSuperset(_ entry: WorkoutExercise) {
        entry.supersetGroup = nil
        normalizeSupersets()
    }

    /// The rest timer runs after the last exercise of a superset, not between its exercises.
    func isLastInSuperset(_ entry: WorkoutExercise) -> Bool {
        guard let group = entry.supersetGroup else { return true }
        return workout.orderedExercises.last { $0.supersetGroup == group } == entry
    }

    /// Clears groups with one member and keeps only the first unbroken run of each group.
    private func normalizeSupersets() {
        let ordered = workout.orderedExercises
        var seen: Set<Int> = []
        var current: Int?
        for entry in ordered {
            guard let group = entry.supersetGroup else { current = nil; continue }
            if group == current { continue }
            if seen.contains(group) { entry.supersetGroup = nil; current = nil; continue }
            seen.insert(group)
            current = group
        }
        for group in seen where ordered.filter({ $0.supersetGroup == group }).count < 2 {
            ordered.first { $0.supersetGroup == group }?.supersetGroup = nil
        }
    }

    // MARK: Saving

    /// Drops unticked sets and empty exercises before a workout is saved.
    func removeUnfinished() {
        for entry in workout.exercises {
            for set in entry.sets where !set.completed {
                entry.sets.removeAll { $0 == set }
                context.delete(set)
            }
            renumberSets(entry)
        }
        for entry in workout.exercises where entry.sets.isEmpty {
            workout.exercises.removeAll { $0 == entry }
            context.delete(entry)
        }
        renumberExercises()
        normalizeSupersets()
    }

    private func renumberSets(_ entry: WorkoutExercise) {
        for (i, s) in entry.orderedSets.enumerated() { s.order = i }
    }

    private func renumberExercises() {
        for (i, e) in workout.orderedExercises.enumerated() { e.order = i }
    }
}
