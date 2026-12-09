import Foundation
import Observation
import SwiftData
import UIKit
import UserNotifications

/// Owns the workout in progress, the rest timer and the Lock Screen / Dynamic Island activity.
/// The workout itself lives in SwiftData (endedAt == nil), so it survives the app being killed.
/// Edits go through `editor`.
@MainActor
@Observable
final class WorkoutSession {
    private(set) var workout: Workout?
    private(set) var editor: WorkoutEditor?
    /// Full-screen logger showing (true) or collapsed to the bar above the tab bar (false).
    var isExpanded = false
    /// Set right after saving, to show the summary.
    var justFinished: Workout?

    private(set) var restEnd: Date?
    private(set) var restTotal: TimeInterval = 0
    /// The set whose tick started the current rest; the logger shows the countdown under it.
    private(set) var restAfterSet: AnyHashable?
    private var restTask: Task<Void, Never>?
    /// Exercise of the most recently ticked set, shown on the Lock Screen.
    private var currentExercise = ""

    private let context: ModelContext
    private let catalog: ExerciseCatalog
    private let activity = WorkoutActivity()

    init(context: ModelContext, catalog: ExerciseCatalog) {
        UNUserNotificationCenter.current().delegate = RestNotificationDelegate.shared
        self.context = context
        self.catalog = catalog
        activity.current = { [weak self] in
            guard let self, let workout = self.workout else { return nil }
            return (workout.uuid, self.activityState)
        }
        let open = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt == nil }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        if let workout = try? context.fetch(open).first {
            attach(workout)
            activity.resume(workout: workout, state: activityState)
        }
        updateIdleTimer()
    }

    var isActive: Bool { workout != nil }

    // MARK: Starting

    func startEmpty() {
        begin(Workout(name: Self.defaultName()))
    }

    func start(_ routine: Routine) {
        guard self.workout == nil else { return }
        let workout = Workout(name: routine.name)
        workout.routineID = routine.stableID()
        for (i, planned) in routine.orderedExercises.enumerated() {
            let entry = WorkoutExercise(exerciseID: planned.exerciseID, order: i, restSeconds: planned.restSeconds,
                                        supersetGroup: planned.supersetGroup)
            entry.sets = planned.orderedSets.enumerated().map { j, s in
                WorkoutSet(order: j, kind: s.kind, weight: s.weight, reps: s.reps, seconds: s.seconds, distance: s.distance)
            }
            if entry.sets.isEmpty { entry.sets = [WorkoutSet(order: 0)] }
            workout.exercises.append(entry)
        }
        begin(workout)
    }

    /// New workout with the same exercises and set targets as a past one.
    func repeatWorkout(_ old: Workout) {
        let workout = Workout(name: old.name)
        for (i, oldEntry) in old.orderedExercises.enumerated() {
            let entry = WorkoutExercise(exerciseID: oldEntry.exerciseID, order: i, restSeconds: oldEntry.restSeconds,
                                        supersetGroup: oldEntry.supersetGroup)
            entry.sets = oldEntry.orderedSets.enumerated().map { j, s in
                WorkoutSet(order: j, kind: s.kind, weight: s.weight, reps: s.reps, seconds: s.seconds, distance: s.distance)
            }
            workout.exercises.append(entry)
        }
        begin(workout)
    }

    private func begin(_ workout: Workout) {
        guard self.workout == nil else { return }
        context.insert(workout)
        context.saveOrLog()
        attach(workout)
        isExpanded = true
        Haptics.start()
        updateIdleTimer()
        currentExercise = workout.orderedExercises.first.map { catalog.name($0.exerciseID) } ?? ""
        activity.start(workout: workout, state: activityState)
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    private func attach(_ workout: Workout) {
        self.workout = workout
        editor = WorkoutEditor(workout: workout, context: context, isLive: true)
    }

    static func defaultName(at date: Date = .now) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: "Morning Workout"
        case 12..<17: "Afternoon Workout"
        case 17..<22: "Evening Workout"
        default: "Night Workout"
        }
    }

    // MARK: Logging

    /// Ticks a set and, for the last exercise of a superset (or a plain exercise), starts its rest timer.
    func toggle(_ set: WorkoutSet, in entry: WorkoutExercise, previous: WorkoutSet?) {
        guard let editor else { return }
        let completed = editor.toggle(set, in: entry, previous: previous)
        context.saveOrLog()
        guard completed else { return }
        currentExercise = nextExercise(after: entry).map { catalog.name($0.exerciseID) } ?? ""
        if entry.restSeconds > 0, editor.isLastInSuperset(entry) {
            restAfterSet = set.rowID
            startRest(seconds: entry.restSeconds)
        } else {
            updateActivity()
        }
    }

    func save() {
        context.saveOrLog()
    }

    /// Where the next unticked set is: the next exercise round a superset, else this exercise
    /// until it's done, else the first later exercise with work left.
    private func nextExercise(after entry: WorkoutExercise) -> WorkoutExercise? {
        guard let workout else { return nil }
        let ordered = workout.orderedExercises
        func hasWork(_ e: WorkoutExercise) -> Bool { e.sets.contains { !$0.completed } }
        if let group = entry.supersetGroup {
            let members = ordered.filter { $0.supersetGroup == group }
            if let i = members.firstIndex(of: entry) {
                let rotated = members[(i + 1)...] + members[...i]
                if let next = rotated.first(where: hasWork) { return next }
            }
        } else if hasWork(entry) {
            return entry
        }
        let after = ordered.drop { $0 != entry }.dropFirst()
        return after.first(where: hasWork) ?? ordered.first(where: hasWork)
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
        updateActivity()
    }

    /// The rest task can wake long after the rest ended (app suspended). Only alert when it's on time.
    nonisolated static func shouldAlertRestOver(end: Date, now: Date) -> Bool { now.timeIntervalSince(end) < 2 }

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
        updateActivity()

        restTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(end.timeIntervalSinceNow, 0)))
            guard !Task.isCancelled, let self else { return }
            if Self.shouldAlertRestOver(end: end, now: .now) {
                Haptics.restOver()
                // The haptic alone misses anyone not holding the phone; VoiceOver users hear it.
                UIAccessibility.post(notification: .announcement, argument: "Rest over. Time for your next set.")
            }
            self.restEnd = nil
            self.updateActivity()
        }
    }

    // MARK: Live Activity

    private var activityState: WorkoutActivityAttributes.ContentState {
        WorkoutActivityAttributes.ContentState(
            exercise: currentExercise,
            setsDone: workout?.completedSets.count ?? 0,
            restStart: restEnd.map { $0.addingTimeInterval(-restTotal) },
            restEnd: restEnd
        )
    }

    private func updateActivity() {
        activity.update(activityState)
    }

    // MARK: Finishing

    /// The first set still to do, in workout order.
    var upNext: (entry: WorkoutExercise, set: WorkoutSet, number: Int)? {
        guard let workout else { return nil }
        for entry in workout.orderedExercises {
            let sets = entry.orderedSets
            if let i = sets.firstIndex(where: { !$0.completed }) {
                return (entry, sets[i], sets.prefix(i).filter { $0.kind != .warmup }.count + 1)
            }
        }
        return nil
    }

    var hasCompletedSets: Bool { !(workout?.completedSets.isEmpty ?? true) }

    /// Drops unticked sets and empty exercises, stamps the end time and returns the saved workout.
    @discardableResult
    func finish(name: String, notes: String) -> Workout? {
        guard let workout, let editor else { return nil }
        editor.removeUnfinished()
        workout.name = name.trimmingCharacters(in: .whitespaces).isEmpty ? Self.defaultName(at: workout.startedAt) : name
        workout.notes = notes
        workout.endedAt = .now
        RoutineHistory.markDone(workout, in: context)
        context.saveOrLog()
        close()
        justFinished = workout
        let context = self.context
        Task {
            await HealthSync.shared.save(workout)
            context.saveOrLog()
        }
        return workout
    }

    func discard() {
        guard let workout else { return }
        context.delete(workout)
        context.saveOrLog()
        close()
    }

    private func close() {
        restTask?.cancel()
        restEnd = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["rest"])
        activity.end()
        workout = nil
        editor = nil
        isExpanded = false
        updateIdleTimer()
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = workout != nil
    }
}

enum RoutineHistory {
    /// Stamps the routine a finished workout was started from as done at the workout's start time. The caller saves.
    @MainActor static func markDone(_ workout: Workout, in context: ModelContext) {
        guard let id = workout.routineID else { return }
        var descriptor = FetchDescriptor<Routine>(predicate: #Predicate { $0.uuid == id })
        descriptor.fetchLimit = 1
        guard let routine = try? context.fetch(descriptor).first else { return }
        if let last = routine.lastStartedAt, last >= workout.startedAt { return }
        routine.lastStartedAt = workout.startedAt
    }
}

/// Lets the rest-over notification play its sound while the app is open, so someone who put the phone down on
/// the bench still hears it. No banner: the rest bar already shows it on screen.
nonisolated final class RestNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = RestNotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        notification.request.identifier == "rest" ? [.sound] : [.banner, .sound]
    }
}

extension Date {
    /// From `now` until this date, for `Text(timerInterval:)`. Once this date has passed it's the empty range at this date
    /// (the text shows 0:00), because `now...self` would trap with the lower bound above the upper.
    func countdownRange(from now: Date = .now) -> ClosedRange<Date> {
        min(now, self)...self
    }
}

/// How far through a rest the bar and ring are. Pure, so it can be tested.
enum RestProgress {
    /// Fraction of the rest left at `date`, clamped to 0...1. `total` <= 0 counts as 1 second.
    static func fraction(end: Date, total: TimeInterval, at date: Date) -> Double {
        let span = total > 0 ? total : 1
        return min(max(end.timeIntervalSince(date) / span, 0), 1)
    }

    /// The tick dates line up with whole seconds before `end`, so the bar moves when the countdown text changes.
    static func tickStart(end: Date, now: Date) -> Date {
        guard end > now else { return now }
        return end.addingTimeInterval(-ceil(end.timeIntervalSince(now)))
    }
}
