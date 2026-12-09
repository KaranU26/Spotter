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

    /// Swaps an exercise for another.
    /// - Live, with sets already ticked: those stay logged as the old exercise. The new one is inserted right after it, in the
    ///   same superset, and takes over the unticked sets with their values cleared (or one empty set if every set was ticked).
    /// - Live, nothing ticked: swaps in place and clears the values.
    /// - Editing a finished workout: swaps in place, keeping the numbers when both exercises are tracked the same way
    ///   (`previousTracking == info.tracking`), clearing them otherwise (including when the old exercise is unknown).
    func replace(_ entry: WorkoutExercise, with info: ExerciseInfo, previousTracking: Tracking?) {
        guard isLive else {
            entry.exerciseID = info.id
            if previousTracking != info.tracking {
                for set in entry.sets { clearValues(set) }
            }
            return
        }
        guard entry.sets.contains(where: \.completed) else {
            entry.exerciseID = info.id
            for set in entry.sets { clearValues(set) }
            return
        }
        let open = entry.orderedSets.filter { !$0.completed }
        let new = WorkoutExercise(exerciseID: info.id, order: 0, restSeconds: entry.restSeconds, supersetGroup: entry.supersetGroup)
        for set in open {
            entry.sets.removeAll { $0 == set }
            clearValues(set)
            new.sets.append(set)
        }
        if new.sets.isEmpty { new.sets = [WorkoutSet(order: 0)] }
        renumberSets(entry)
        renumberSets(new)
        var list = workout.orderedExercises
        if let i = list.firstIndex(of: entry) { list.insert(new, at: i + 1) } else { list.append(new) }
        workout.exercises.append(new)
        reorder(list)
    }

    private func clearValues(_ set: WorkoutSet) {
        set.weight = nil
        set.reps = nil
        set.seconds = nil
        set.distance = nil
        set.rpe = nil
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

    /// What a deleted set held, so it can be put back.
    struct SetSnapshot {
        let index: Int
        let kind: SetKind
        let weight: Double?
        let reps: Int?
        let seconds: Int?
        let distance: Double?
        let rpe: Double?
        let completed: Bool
        let completedAt: Date?
        let uuid: UUID?

        init(_ set: WorkoutSet, index: Int) {
            self.index = index
            uuid = set.uuid
            kind = set.kind
            weight = set.weight
            reps = set.reps
            seconds = set.seconds
            distance = set.distance
            rpe = set.rpe
            completed = set.completed
            completedAt = set.completedAt
        }

        func make(order: Int) -> WorkoutSet {
            let set = WorkoutSet(order: order, kind: kind, weight: weight, reps: reps, seconds: seconds, distance: distance, rpe: rpe)
            set.completed = completed
            set.completedAt = completedAt
            set.uuid = uuid ?? UUID()
            return set
        }
    }

    /// Deletes a set and returns what's needed to undo it.
    func removeForUndo(_ set: WorkoutSet, from entry: WorkoutExercise) -> SetSnapshot {
        let snapshot = SetSnapshot(set, index: entry.orderedSets.firstIndex(of: set) ?? entry.sets.count)
        remove(set, from: entry)
        return snapshot
    }

    func restore(_ snapshot: SetSnapshot, in entry: WorkoutExercise) {
        var sets = entry.orderedSets
        let set = snapshot.make(order: 0)
        sets.insert(set, at: min(snapshot.index, sets.count))
        entry.sets.append(set)
        for (i, s) in sets.enumerated() { s.order = i }
    }

    /// Another entry's superset group before a removal changed it.
    struct PartnerGroup {
        let entry: WorkoutExercise
        let group: Int?
    }

    /// What a removed exercise held.
    struct ExerciseSnapshot {
        let exerciseID: String
        let order: Int
        let notes: String
        let restSeconds: Int
        let supersetGroup: Int?
        let sets: [SetSnapshot]
        /// The other entries whose superset group changed because of the removal, with their group before it.
        let partnerGroups: [PartnerGroup]
    }

    /// Removes an exercise and returns what's needed to undo it.
    func removeForUndo(_ entry: WorkoutExercise) -> ExerciseSnapshot {
        let before = workout.exercises.filter { $0 != entry }.map { PartnerGroup(entry: $0, group: $0.supersetGroup) }
        let sets = entry.orderedSets.enumerated().map { SetSnapshot($1, index: $0) }
        let (id, order, notes, rest, group) = (entry.exerciseID, entry.order, entry.notes, entry.restSeconds, entry.supersetGroup)
        remove(entry)
        let changed = before.filter { $0.entry.supersetGroup != $0.group }
        return ExerciseSnapshot(exerciseID: id, order: order, notes: notes, restSeconds: rest, supersetGroup: group,
                                sets: sets, partnerGroups: changed)
    }

    func restore(_ snapshot: ExerciseSnapshot) {
        var list = workout.orderedExercises
        let entry = WorkoutExercise(exerciseID: snapshot.exerciseID, order: 0, restSeconds: snapshot.restSeconds,
                                    supersetGroup: snapshot.supersetGroup)
        entry.notes = snapshot.notes
        entry.sets = snapshot.sets.enumerated().map { $1.make(order: $0) }
        list.insert(entry, at: min(snapshot.order, list.count))
        workout.exercises.append(entry)
        for partner in snapshot.partnerGroups where workout.exercises.contains(partner.entry) {
            partner.entry.supersetGroup = partner.group
        }
        reorder(list)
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
        Haptics.setDone()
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

    /// Puts `a` and `b` in one superset and keeps them together. When only `b` is already in a superset, `a` joins it (and
    /// moves next to its last member); otherwise `b` joins `a`'s group and moves right after it.
    func superset(_ a: WorkoutExercise, with b: WorkoutExercise) {
        guard a != b else { return }
        let group = a.supersetGroup ?? b.supersetGroup ?? ((workout.exercises.compactMap(\.supersetGroup).max() ?? 0) + 1)
        // The one joining: `a` when only `b` is already in a superset, otherwise `b`.
        let mover = (a.supersetGroup == nil && b.supersetGroup != nil) ? a : b
        let anchor = mover == a ? b : a
        a.supersetGroup = group
        b.supersetGroup = group
        var list = workout.orderedExercises.filter { $0 != mover }
        let lastMember = list.lastIndex { $0.supersetGroup == group } ?? list.firstIndex(of: anchor) ?? list.count - 1
        list.insert(mover, at: lastMember + 1)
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
