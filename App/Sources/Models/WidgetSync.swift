import AppIntents
import Foundation
import SwiftData
import WidgetKit

/// Writes the widget snapshot and refreshes widgets and Siri's routine list.
/// Called on launch, when the app goes to the background and after a workout starts or ends.
@MainActor
enum WidgetSync {
    static func update(context: ModelContext, catalog: ExerciseCatalog, session: WorkoutSession? = nil) {
        let finished = (try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil },
                                                                    sortBy: [SortDescriptor(\.startedAt, order: .reverse)]))) ?? []
        let routines = (try? context.fetch(FetchDescriptor<Routine>())) ?? []
        let bodyweight = UserDefaults.standard.double(forKey: BodyWeight.key)
        let unit = UserDefaults.standard.string(forKey: WeightUnit.storageKey) ?? WeightUnit.kg.rawValue

        // One instant and one calendar for the whole snapshot, so its parts always agree.
        let now = Date.now
        let calendar = Calendar.current
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let thisWeek = finished.filter { $0.startedAt >= weekStart }
        let trainedDays = Set(thisWeek.map { calendar.startOfDay(for: $0.startedAt) })
        let week = (0..<7).compactMap { i in
            calendar.date(byAdding: .day, value: i, to: weekStart).map { WidgetSnapshot.Day(date: $0, trained: trainedDays.contains($0)) }
        }

        let last = finished.first.map {
            WidgetSnapshot.LastWorkout(name: $0.name, date: $0.startedAt, sets: $0.completedSets.count, minutes: Int($0.duration / 60))
        }
        // Up next: the routine started longest ago (never-started ones first).
        let upNext = routines.min { ($0.lastStartedAt ?? .distantPast) < ($1.lastStartedAt ?? .distantPast) }.map {
            WidgetSnapshot.RoutineItem(id: $0.stableID(), name: $0.name, exercises: $0.exercises.count)
        }
        if context.hasChanges, context.autosaveEnabled { context.saveOrLog() }   // persist any new routine ids

        let active = session?.workout
        let snapshot = WidgetSnapshot(
            generated: now,
            streak: Stats.streak(finished, now: now, calendar: calendar),
            workoutsThisWeek: thisWeek.count,
            volumeThisWeek: thisWeek.reduce(0) { $0 + $1.volume(catalog, bodyweight: bodyweight) },
            unit: unit,
            week: week,
            last: last,
            upNext: upNext,
            activeWorkoutName: active?.name,
            activeSince: active?.startedAt,
            lastTrainedWeekStart: finished.max(by: { $0.startedAt < $1.startedAt })
                .map { Stats.weekStart($0.startedAt, calendar: calendar) },
            weekKey: WidgetSnapshot.weekKey(for: now, calendar: calendar)
        )
        snapshot.save()
        WidgetCenter.shared.reloadAllTimelines()
        LiftShortcuts.updateAppShortcutParameters()
    }
}
