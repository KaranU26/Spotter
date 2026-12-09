import Foundation
import SwiftData

/// Editing a finished workout in a private context, so nothing reaches the store (or the rest of the app) until Save,
/// and Cancel can always throw the edits away, whatever else saves meanwhile.
@MainActor
final class WorkoutEditSession {
    /// The copy being edited. Belongs to `context`, not the main context.
    let workout: Workout
    let editor: WorkoutEditor
    private let context: ModelContext
    /// The main-context workout the edits are written back onto on Save.
    private let original: Workout

    enum EditError: Error { case workoutGone }

    /// Nil when the workout is no longer in the store (deleted elsewhere). `original` must already be saved.
    init?(editing original: Workout, container: ModelContainer) {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let id = original.persistentModelID
        var descriptor = FetchDescriptor<Workout>(predicate: #Predicate { $0.persistentModelID == id })
        descriptor.fetchLimit = 1
        guard let copy = try? context.fetch(descriptor).first else { return nil }
        self.context = context
        self.original = original
        self.workout = copy
        self.editor = WorkoutEditor(workout: copy, context: context, isLive: false)
    }

    var hasChanges: Bool { context.hasChanges }

    /// Writes the draft onto the original, drops unticked sets and empty exercises, sets the end from the length in minutes (at least 1) and saves to the store.
    /// Throws if the save fails; the edits stay pending so the user can try again.
    /// The private context is never saved: the edited values are written onto the original (main-context) workout, so every
    /// main-context reader sees them at once (a sibling context's save isn't picked up by objects already loaded).
    func save(durationMinutes: Double?) throws {
        // Checked first: once the original is deleted in the store, the private copy's backing data is gone too.
        guard let target = original.modelContext, !original.isDeleted else { throw EditError.workoutGone }
        // Flush other pending main-context work first (a live workout's edits, say), so the rollback below can only
        // ever undo this session's changes. If the flush fails, throw with that work intact.
        if target.hasChanges { try target.save() }
        original.name = workout.name
        original.notes = workout.notes
        original.startedAt = workout.startedAt
        original.endedAt = workout.startedAt.addingTimeInterval(max(durationMinutes ?? 1, 1) * 60)
        // Rebuild the exercises from the copy; sets cascade with their exercise.
        for old in original.exercises { target.delete(old) }
        original.exercises = []
        for copyEntry in workout.orderedExercises {
            let entry = WorkoutExercise(exerciseID: copyEntry.exerciseID, order: copyEntry.order,
                                        restSeconds: copyEntry.restSeconds, supersetGroup: copyEntry.supersetGroup)
            entry.notes = copyEntry.notes
            entry.sets = copyEntry.orderedSets.enumerated().map { WorkoutEditor.SetSnapshot($1, index: $0).make(order: $0) }
            original.exercises.append(entry)
        }
        // Drop unticked sets and empty exercises on the main-context graph, so a failed save leaves the draft whole.
        WorkoutEditor(workout: original, context: target, isLive: false).removeUnfinished()
        do {
            try target.save()
        } catch {
            target.rollback()
            throw error
        }
        context.rollback()
    }

    /// After `save`: replaces the workout in Apple Health and saves the new Health ID.
    func resaveToHealth() async {
        await HealthSync.shared.resave(original)
        original.modelContext?.saveOrLog()
    }

    /// Throws every unsaved edit away.
    func discard() {
        context.rollback()
    }
}
