import Foundation
import SwiftData
import Testing
@testable import Lift

@MainActor
private func makeContainer() throws -> ModelContainer {
    try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
}

private func gregorian(firstWeekday: Int = 2, zone: String = "UTC") -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.firstWeekday = firstWeekday
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

private func date(_ y: Int, _ m: Int, _ d: Int, _ hour: Int = 12, calendar: Calendar) -> Date {
    calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
}

private func finished(_ start: Date) -> Workout {
    let w = Workout(name: "W", startedAt: start)
    w.endedAt = start.addingTimeInterval(3600)
    return w
}

// MARK: - Supersets

@MainActor
@Suite("Superset fixes")
struct SupersetFixTests {
    private func setup(_ build: (Workout) -> [WorkoutExercise]) throws -> (Workout, WorkoutEditor, [WorkoutExercise], ModelContainer) {
        let container = try makeContainer()
        let workout = Workout(name: "W")
        container.mainContext.insert(workout)
        let entries = build(workout)
        workout.exercises = entries
        return (workout, WorkoutEditor(workout: workout, context: container.mainContext, isLive: true), entries, container)
    }

    private func entry(_ id: String, _ order: Int, group: Int? = nil) -> WorkoutExercise {
        let e = WorkoutExercise(exerciseID: id, order: order, restSeconds: 90, supersetGroup: group)
        e.sets = [WorkoutSet(order: 0)]
        return e
    }

    @Test func joiningADistantSupersetMovesTheJoiner() throws {
        let (workout, editor, e, container) = try setup { _ in
            [entry("A", 0), entry("X", 1), entry("B", 2, group: 1), entry("C", 3, group: 1)]
        }
        editor.superset(e[0], with: e[2])
        #expect(workout.orderedExercises.map(\.exerciseID) == ["X", "B", "C", "A"])
        #expect(e[0].supersetGroup == 1 && e[2].supersetGroup == 1 && e[3].supersetGroup == 1)
        #expect(e[1].supersetGroup == nil)
        withExtendedLifetime(container) {}
    }

    @Test func neitherInASuperset() throws {
        let (workout, editor, e, container) = try setup { _ in [entry("A", 0), entry("X", 1), entry("B", 2)] }
        editor.superset(e[0], with: e[2])
        #expect(workout.orderedExercises.map(\.exerciseID) == ["A", "B", "X"])
        #expect(e[0].supersetGroup != nil && e[0].supersetGroup == e[2].supersetGroup)
        #expect(e[1].supersetGroup == nil)
        withExtendedLifetime(container) {}
    }

    @Test func undoRestoresThePartnersGroup() throws {
        let (workout, editor, e, container) = try setup { _ in [entry("A", 0, group: 1), entry("B", 1, group: 1), entry("C", 2)] }
        let snapshot = editor.removeForUndo(e[0])
        #expect(e[1].supersetGroup == nil)
        editor.restore(snapshot)
        let list = workout.orderedExercises
        #expect(list.map(\.exerciseID) == ["A", "B", "C"])
        #expect(list[0].supersetGroup != nil && list[0].supersetGroup == list[1].supersetGroup)
        #expect(list[2].supersetGroup == nil)
        withExtendedLifetime(container) {}
    }
}

// MARK: - Custom exercises

@MainActor
@Suite("Archived custom exercises")
struct ArchivedExerciseTests {
    @Test func catalogHidesButResolvesArchived() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let active = CustomExercise(name: "Active Curl", equipment: "dumbbell", muscle: "biceps", tracking: .weightReps, animationID: nil)
        let old = CustomExercise(name: "Old Hold", equipment: "bodyweight", muscle: "abdominals", tracking: .duration, animationID: nil)
        old.isArchived = true
        context.insert(active)
        context.insert(old)
        try context.save()
        let catalog = ExerciseCatalog()
        catalog.reloadCustom(from: context)
        #expect(catalog.exercises.contains { $0.id == active.id })
        #expect(!catalog.exercises.contains { $0.id == old.id })
        #expect(catalog.archived.map(\.id) == [old.id])
        let resolved = try #require(catalog[old.id])
        #expect(resolved.isArchived)
        #expect(resolved.tracking == .duration)
        #expect(catalog.name(old.id) == "Old Hold")
        withExtendedLifetime(container) {}
    }

    @Test func usageCountsDistinctWorkoutsAndRoutines() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let w1 = Workout(name: "One")
        let e1 = WorkoutExercise(exerciseID: "custom-x", order: 0, restSeconds: 90)
        let e2 = WorkoutExercise(exerciseID: "custom-x", order: 1, restSeconds: 90)
        w1.exercises = [e1, e2]
        let w2 = Workout(name: "Two")
        w2.exercises = [WorkoutExercise(exerciseID: "custom-x", order: 0, restSeconds: 90)]
        let r = Routine(name: "R")
        r.exercises = [RoutineExercise(exerciseID: "custom-x", order: 0, restSeconds: 90)]
        [w1, w2].forEach(context.insert)
        context.insert(r)
        try context.save()
        let used = try #require(Stats.usage(of: "custom-x", in: context))
        #expect(used.workouts == 2 && used.routines == 1)
        let none = try #require(Stats.usage(of: "custom-unused", in: context))
        #expect(none.workouts == 0 && none.routines == 0)
        #expect(Stats.isUsed(used) && !Stats.isUsed(none))
        #expect(Stats.isUsed(nil))   // a failed check counts as used
        withExtendedLifetime(container) {}
    }
}

@Suite("Custom exercise removal")
struct RemovalDecisionTests {
    @Test func decision() {
        typealias Detail = ExerciseDetailView
        #expect(Detail.removal(isArchived: true, usage: (0, 0), insideEditor: false) == .restore)
        #expect(Detail.removal(isArchived: false, usage: (0, 0), insideEditor: false) == .delete)
        #expect(Detail.removal(isArchived: false, usage: (1, 0), insideEditor: false) == .archive)
        #expect(Detail.removal(isArchived: false, usage: nil, insideEditor: false) == .archive)
        // An open editor can hold the id, so even an unused exercise is archived there.
        #expect(Detail.removal(isArchived: false, usage: (0, 0), insideEditor: true) == .archive)
    }
}

// MARK: - Streaks

@MainActor
@Suite("Streaks")
struct StreakTests {
    let cal = gregorian()
    var now: Date { date(2026, 12, 2, calendar: cal) }   // a Wednesday

    private func weeksAgo(_ n: Int) -> Workout { finished(cal.date(byAdding: .weekOfYear, value: -n, to: now)!) }

    @Test func thisWeekAndTheTwoBefore() {
        #expect(Stats.streak([weeksAgo(0), weeksAgo(1), weeksAgo(2)], now: now, calendar: cal) == 3)
        #expect(Stats.streak([weeksAgo(0), weeksAgo(2)], now: now, calendar: cal) == 1)
    }

    @Test func emptyThisWeekStillCountsLastWeek() {
        #expect(Stats.streak([weeksAgo(1), weeksAgo(2)], now: now, calendar: cal) == 2)
        #expect(Stats.streak([weeksAgo(2), weeksAgo(3)], now: now, calendar: cal) == 0)
        #expect(Stats.streak([], now: now, calendar: cal) == 0)
    }

    @Test func unfinishedWorkoutsDontCount() {
        let open = Workout(name: "Open", startedAt: now)
        #expect(Stats.streak([open], now: now, calendar: cal) == 0)
    }

    @Test func noCap() {
        let all = (0..<150).map(weeksAgo)
        #expect(Stats.streak(all, now: now, calendar: cal) == 150)
        #expect(Stats.longestStreak(all, calendar: cal) == 150)
        let ancient = (600..<700).map(weeksAgo)
        #expect(Stats.longestStreak(ancient, calendar: cal) == 100)
    }

    @Test func firstWeekdayMatters() {
        let sunday = date(2026, 11, 29, calendar: cal), monday = date(2026, 11, 30, calendar: cal)
        let workouts = [finished(sunday), finished(monday)]
        let mondayFirst = gregorian(firstWeekday: 2), sundayFirst = gregorian(firstWeekday: 1)
        #expect(Stats.weekStart(sunday, calendar: mondayFirst) != Stats.weekStart(monday, calendar: mondayFirst))
        #expect(Stats.weekStart(sunday, calendar: sundayFirst) == Stats.weekStart(monday, calendar: sundayFirst))
        #expect(Stats.longestStreak(workouts, calendar: mondayFirst) == 2)
        #expect(Stats.longestStreak(workouts, calendar: sundayFirst) == 1)
    }

    @Test func daylightSaving() {
        let ny = gregorian(firstWeekday: 1, zone: "America/New_York")
        for (y, m, d) in [(2026, 2, 22), (2026, 10, 18)] {
            let start = date(y, m, d, calendar: ny)
            let weeks = (0..<5).map { finished(ny.date(byAdding: .day, value: 7 * $0, to: start)!) }
            #expect(Stats.longestStreak(weeks, calendar: ny) == 5)
            let now = ny.date(byAdding: .day, value: 28, to: start)!
            #expect(Stats.streak(weeks, now: now, calendar: ny) == 5)
        }
    }

    @Test func yearBoundary() {
        let weekly = [date(2026, 12, 21, calendar: cal), date(2026, 12, 28, calendar: cal),
                      date(2027, 1, 4, calendar: cal), date(2027, 1, 11, calendar: cal)].map(finished)
        #expect(Stats.longestStreak(weekly, calendar: cal) == 4)
        let ends = [finished(date(2026, 12, 28, calendar: cal)), finished(date(2027, 1, 10, calendar: cal))]
        #expect(Stats.longestStreak(ends, calendar: cal) == 2)
    }
}

// MARK: - Widget

@Suite("Widget snapshot")
struct WidgetSnapshotTests {
    let cal = gregorian()

    private func snapshot(weekOf day: Date, lastTrained: Date?, streak: Int = 5) -> WidgetSnapshot {
        let start = cal.dateInterval(of: .weekOfYear, for: day)!.start
        let week = (0..<7).map { WidgetSnapshot.Day(date: cal.date(byAdding: .day, value: $0, to: start)!, trained: $0 == 0) }
        return WidgetSnapshot(generated: day, streak: streak, workoutsThisWeek: 1, volumeThisWeek: 500, unit: "kg", week: week,
                              last: nil, upNext: nil, activeWorkoutName: nil, activeSince: nil, lastTrainedWeekStart: lastTrained)
    }

    @Test func rolledOver() {
        let weekA = date(2026, 11, 30, calendar: cal)
        let sameWeek = snapshot(weekOf: weekA, lastTrained: weekA).rolledOver(to: date(2026, 12, 3, calendar: cal), calendar: cal)
        #expect(sameWeek.streak == 5 && sameWeek.workoutsThisWeek == 1 && sameWeek.week[0].trained)

        let next = snapshot(weekOf: weekA, lastTrained: weekA).rolledOver(to: date(2026, 12, 8, calendar: cal), calendar: cal)
        #expect(next.streak == 5)
        #expect(next.workoutsThisWeek == 0 && next.volumeThisWeek == 0 && next.week.allSatisfy { !$0.trained })
        #expect(next.week[0].date == date(2026, 12, 7, 0, calendar: cal))

        let missed = snapshot(weekOf: weekA, lastTrained: weekA).rolledOver(to: date(2026, 12, 15, calendar: cal), calendar: cal)
        #expect(missed.streak == 0)

        let unknown = snapshot(weekOf: weekA, lastTrained: nil).rolledOver(to: date(2026, 12, 8, calendar: cal), calendar: cal)
        #expect(unknown.streak == 0)
    }

    private func written(by calendar: Calendar, workout: Date?, marker: Date?, streak: Int = 4) -> WidgetSnapshot {
        let anchor = workout ?? date(2026, 11, 30, calendar: calendar)
        let start = calendar.dateInterval(of: .weekOfYear, for: anchor)!.start
        let week = (0..<7).map { WidgetSnapshot.Day(date: calendar.date(byAdding: .day, value: $0, to: start)!, trained: false) }
        let last = workout.map { WidgetSnapshot.LastWorkout(name: "W", date: $0, sets: 3, minutes: 30) }
        return WidgetSnapshot(generated: anchor, streak: streak, workoutsThisWeek: 1, volumeThisWeek: 1, unit: "kg", week: week,
                              last: last, upNext: nil, activeWorkoutName: nil, activeSince: nil, lastTrainedWeekStart: marker)
    }

    @Test func timeZonesUseTheRealWorkoutTime() {
        let toronto = gregorian(zone: "America/Toronto"), vancouver = gregorian(zone: "America/Vancouver")
        // (a) Mon 30 Nov 01:00 in Toronto is Sun 29 Nov in Vancouver: two weeks back there, so the streak resets.
        let a = written(by: toronto, workout: date(2026, 11, 30, 1, calendar: toronto),
                      marker: date(2026, 11, 30, 0, calendar: toronto))
        #expect(a.rolledOver(to: date(2026, 12, 7, calendar: vancouver), calendar: vancouver).streak == 0)
        // (b) Sun 29 Nov 23:00 in Vancouver is Mon 30 Nov in Toronto: last week there, so the streak is kept.
        let b = written(by: vancouver, workout: date(2026, 11, 29, 23, calendar: vancouver),
                      marker: date(2026, 11, 23, 0, calendar: vancouver))
        #expect(b.rolledOver(to: date(2026, 12, 7, calendar: toronto), calendar: toronto).streak == 4)
    }

    @Test func sameZoneStreakDecision() {
        let cal = gregorian()
        let now = date(2026, 12, 7, calendar: cal)
        let lastWeek = written(by: cal, workout: date(2026, 12, 2, calendar: cal), marker: nil)
        #expect(lastWeek.rolledOver(to: now, calendar: cal).streak == 4)
        let twoWeeks = written(by: cal, workout: date(2026, 11, 25, calendar: cal), marker: nil)
        #expect(twoWeeks.rolledOver(to: now, calendar: cal).streak == 0)
    }

    @Test func markerIsTheFallbackWhenThereIsNoLastWorkout() {
        let cal = gregorian()
        let now = date(2026, 12, 7, calendar: cal)
        let markerLastWeek = written(by: cal, workout: nil, marker: date(2026, 11, 30, 0, calendar: cal))
        #expect(markerLastWeek.rolledOver(to: now, calendar: cal).streak == 4)
        let markerOld = written(by: cal, workout: nil, marker: date(2026, 11, 23, 0, calendar: cal))
        #expect(markerOld.rolledOver(to: now, calendar: cal).streak == 0)
        let neither = written(by: cal, workout: nil, marker: nil)
        #expect(neither.rolledOver(to: now, calendar: cal).streak == 0)
    }

    @Test func emptySnapshot() {
        let empty = WidgetSnapshot.empty(now: date(2026, 12, 2, calendar: cal), calendar: cal)
        #expect(empty.streak == 0 && empty.workoutsThisWeek == 0 && empty.volumeThisWeek == 0)
        #expect(empty.week.count == 7 && empty.week.allSatisfy { !$0.trained })
        #expect(empty.last == nil && empty.upNext == nil && empty.activeWorkoutName == nil && empty.activeSince == nil)
    }
}

// MARK: - Body weight

@MainActor
@Suite("Body weight setting")
struct BodyWeightSettingTests {
    private func defaults() -> (UserDefaults, String) {
        let name = "batch2-\(UUID())"
        return (UserDefaults(suiteName: name)!, name)
    }

    @Test func syncClearsWithoutWeighIns() throws {
        let container = try makeContainer()
        let (store, name) = defaults()
        store.set(80.0, forKey: BodyWeight.key)
        BodyWeight.sync(container.mainContext, defaults: store)
        #expect(store.object(forKey: BodyWeight.key) == nil)
        container.mainContext.insert(BodyMeasurement(date: .now, kind: .weight, value: 75))
        BodyWeight.sync(container.mainContext, defaults: store)
        #expect(store.double(forKey: BodyWeight.key) == 75)
        store.removePersistentDomain(forName: name)
        withExtendedLifetime(container) {}
    }

    @Test func migratesOnlyOnce() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let (store, name) = defaults()
        store.set(80.0, forKey: BodyWeight.key)
        BodyWeight.migrateSetting(context, defaults: store)
        #expect(try context.fetchCount(FetchDescriptor<BodyMeasurement>()) == 1)
        try context.delete(model: BodyMeasurement.self)
        try context.save()
        BodyWeight.sync(context, defaults: store)
        store.set(80.0, forKey: BodyWeight.key)   // a positive value again: only the flag can stop a second migration
        BodyWeight.migrateSetting(context, defaults: store)
        #expect(try context.fetchCount(FetchDescriptor<BodyMeasurement>()) == 0)
        store.removePersistentDomain(forName: name)
        withExtendedLifetime(container) {}
    }
}

// MARK: - Recap

@Suite("Recap comparison")
struct RecapWindowTests {
    let cal = gregorian()

    @Test func sameDaysOfLastMonth() throws {
        let window = try #require(Recap.comparisonWindow(for: date(2026, 12, 1, 0, calendar: cal),
                                                         now: date(2026, 12, 2, 15, calendar: cal), calendar: cal))
        #expect(window.start == date(2026, 11, 1, 0, calendar: cal))
        #expect(window.end == date(2026, 11, 3, 0, calendar: cal))
    }

    @Test func clampedToMonthEnd() throws {
        let window = try #require(Recap.comparisonWindow(for: date(2027, 3, 1, 0, calendar: cal),
                                                         now: date(2027, 3, 31, 9, calendar: cal), calendar: cal))
        #expect(window.start == date(2027, 2, 1, 0, calendar: cal))
        #expect(window.end == date(2027, 3, 1, 0, calendar: cal))
    }

    @Test func finishedMonthUsesWholePreviousMonth() throws {
        let window = try #require(Recap.comparisonWindow(for: date(2026, 10, 1, 0, calendar: cal),
                                                         now: date(2026, 12, 2, calendar: cal), calendar: cal))
        #expect(window.start == date(2026, 9, 1, 0, calendar: cal))
        #expect(window.end == date(2026, 10, 1, 0, calendar: cal))
    }
}

@Suite("Recap comparison boundaries")
struct RecapBoundaryTests {
    @Test func midnightOnTheFirstIsTheNextMonth() throws {
        let cal = gregorian()
        let window = try #require(Recap.comparisonWindow(for: date(2026, 11, 1, 0, calendar: cal),
                                                         now: date(2026, 12, 1, 0, calendar: cal), calendar: cal))
        #expect(window.start == date(2026, 10, 1, 0, calendar: cal))
        #expect(window.end == date(2026, 11, 1, 0, calendar: cal))
    }

    /// Santiago skips midnight on 6 Sep 2026, so that day starts at 01:00 and the window must still end at the next midnight.
    @Test func daylightSavingMidnightGap() throws {
        let cal = gregorian(zone: "America/Santiago")
        let window = try #require(Recap.comparisonWindow(for: date(2026, 10, 1, 0, calendar: cal),
                                                         now: date(2026, 10, 6, 15, calendar: cal), calendar: cal))
        #expect(window.start == date(2026, 9, 1, 0, calendar: cal))
        #expect(window.end == date(2026, 9, 7, 0, calendar: cal))
    }
}

// MARK: - Routines

@MainActor
@Suite("Routine history")
struct RoutineHistoryTests {
    @Test func marksDoneAtTheWorkoutsStart() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let routine = Routine(name: "Push")
        let id = routine.stableID()
        context.insert(routine)
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        let workout = finished(start)
        workout.routineID = id
        context.insert(workout)
        RoutineHistory.markDone(workout, in: context)
        #expect(routine.lastStartedAt == start)

        // Never backwards.
        let earlier = finished(start.addingTimeInterval(-86_400))
        earlier.routineID = id
        context.insert(earlier)
        RoutineHistory.markDone(earlier, in: context)
        #expect(routine.lastStartedAt == start)
        withExtendedLifetime(container) {}
    }

    @Test func workoutWithoutRoutineChangesNothing() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let routine = Routine(name: "Push")
        _ = routine.stableID()
        context.insert(routine)
        let workout = finished(.now)
        context.insert(workout)
        RoutineHistory.markDone(workout, in: context)
        #expect(routine.lastStartedAt == nil)
        withExtendedLifetime(container) {}
    }
}

// MARK: - CSV

@MainActor
@Suite("CSV dates and escaping")
struct CSVBatch2Tests {
    @Test func dayFirstDetection() {
        let us = Locale(identifier: "en_US"), gb = Locale(identifier: "en_GB")
        #expect(WorkoutImporter.dayFirst(["03/04/2026 10:00", "25/04/2026 10:00"], locale: us))
        #expect(!WorkoutImporter.dayFirst(["04/25/2026 10:00"], locale: gb))
        #expect(!WorkoutImporter.dayFirst(["03/04/2026 10:00"], locale: us))
        #expect(WorkoutImporter.dayFirst(["03/04/2026 10:00"], locale: gb))
    }

    private func ymd(_ date: Date?) -> [Int?] {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date ?? .distantPast)
        return [c.year, c.month, c.day]
    }

    @Test func slashDatesGoOnlyToSlashFormats() {
        #expect(ymd(WorkoutImporter.parseDate("03/04/2026 09:00", dayFirst: false)) == [2026, 3, 4])
        #expect(ymd(WorkoutImporter.parseDate("03/04/2026 09:00", dayFirst: true)) == [2026, 4, 3])
        #expect(ymd(WorkoutImporter.parseDate("03/04/26 09:00", dayFirst: false)) == [2026, 3, 4])
        #expect(ymd(WorkoutImporter.parseDate("03/04/26 09:00", dayFirst: true)) == [2026, 4, 3])
        #expect(WorkoutImporter.parseDate("03/04/202 09:00") == nil)
        #expect(WorkoutImporter.parseDate("03/04/2 09:00") == nil)
        #expect(WorkoutImporter.parseDate("03/04/2 09:00", dayFirst: true) == nil)
    }

    @Test func escapingRoundTrips() {
        for text in ["'=SUM(1)", "''=SUM(1)", "=SUM(1)", "-12", "'Push", "Push", "+1\n", "\r\nnote", ""] {
            #expect(CSVText.unescape(CSVText.escape(text)) == text, "\(text.debugDescription)")
        }
        #expect(CSVText.escape("'=SUM(1)") != CSVText.escape("=SUM(1)"))
        #expect(CSVText.escape("-12") == "'-12")
    }

    @Test func tabOnlyNotesRoundTripExactly() throws {
        let container = try makeContainer()
        let workout = finished(Date(timeIntervalSince1970: 1_750_000_000))
        workout.notes = "\t"
        let entry = WorkoutExercise(exerciseID: "bench", order: 0, restSeconds: 90)
        entry.notes = "\t"
        let set = WorkoutSet(order: 0, weight: 100, reps: 5)
        set.completed = true
        entry.sets = [set]
        workout.exercises = [entry]
        container.mainContext.insert(workout)
        let imported = try WorkoutImporter.parse(WorkoutExporter.csv([workout], catalog: ExerciseCatalog()), unit: .kg)
        #expect(imported.workouts[0].notes == "\t")
        #expect(imported.workouts[0].exercises[0].notes == "\t")
        withExtendedLifetime(container) {}
    }

    @Test func apostropheAndCRLFNotesSurviveExport() throws {
        let container = try makeContainer()
        let workout = finished(Date(timeIntervalSince1970: 1_750_000_000))
        workout.name = "'=SUM(1)"
        workout.notes = "\r\nline two, with \"quotes\"\r\nline three"
        let entry = WorkoutExercise(exerciseID: "bench", order: 0, restSeconds: 90)
        entry.notes = "-12"
        let set = WorkoutSet(order: 0, weight: 100, reps: 5)
        set.completed = true
        entry.sets = [set]
        workout.exercises = [entry]
        container.mainContext.insert(workout)
        let csv = WorkoutExporter.csv([workout], catalog: ExerciseCatalog())
        let rows = CSV.parse(csv)
        #expect(rows.count == 2)
        #expect(rows[1].count == rows[0].count)
        let imported = try WorkoutImporter.parse(csv, unit: .kg)
        #expect(imported.workouts[0].name == "'=SUM(1)")
        #expect(imported.workouts[0].notes == workout.notes.trimmingCharacters(in: .whitespaces))
        #expect(imported.workouts[0].exercises[0].notes == "-12")
        withExtendedLifetime(container) {}
    }

    @Test func strongSlashDatesDecidedPerFile() throws {
        let text = """
        Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps
        25/04/2026 10:00,"Push",1h,"Bench Press (Barbell)",1,80,5
        03/04/2026 09:00,"Legs",1h,"Squat (Barbell)",1,100,5
        """
        let result = try WorkoutImporter.parse(text, unit: .kg)
        #expect(result.workouts.count == 2)
        let parts = Calendar.current.dateComponents([.month, .day], from: result.workouts[1].start)
        #expect(parts.month == 4 && parts.day == 3)
    }

    @Test func exportEscapesTextAndImportReverses() throws {
        let container = try makeContainer()
        let workout = finished(Date(timeIntervalSince1970: 1_750_000_000))
        workout.name = "=SUM(1)"
        workout.notes = "+note"
        let entry = WorkoutExercise(exerciseID: "bench", order: 0, restSeconds: 90)
        let set = WorkoutSet(order: 0, weight: 100, reps: 5)
        set.completed = true
        entry.sets = [set]
        entry.notes = "@gym"
        workout.exercises = [entry]
        container.mainContext.insert(workout)

        let csv = WorkoutExporter.csv([workout], catalog: ExerciseCatalog())
        let rows = CSV.parse(csv)
        let header = rows[0], row = rows[1]
        func field(_ name: String) -> String { row[header.firstIndex(of: name)!] }
        #expect(field("title") == "'=SUM(1)")
        #expect(field("description") == "'+note")
        #expect(field("exercise_notes") == "'@gym")
        #expect(field("weight_kg") == "100" && field("reps") == "5" && field("set_index") == "0")

        let imported = try WorkoutImporter.parse(csv, unit: .kg)
        #expect(imported.workouts[0].name == "=SUM(1)")
        #expect(imported.workouts[0].notes == "+note")
        #expect(imported.workouts[0].exercises[0].notes == "@gym")
        #expect(CSVText.escape("Push") == "Push")
        #expect(CSVText.unescape("'Push") == "'Push")
        withExtendedLifetime(container) {}
    }
}

// MARK: - Chart

@MainActor
@Suite("Least assistance metric")
struct LeastAssistanceTests {
    @Test func metric() throws {
        #expect(ProgressMetric.available(for: .assistedReps) == [.mostReps, .totalReps, .leastAssistance])
        let container = try makeContainer()
        let workout = finished(.now)
        let entry = WorkoutExercise(exerciseID: "assisted", order: 0, restSeconds: 90)
        func set(_ order: Int, _ weight: Double?, _ reps: Int) -> WorkoutSet {
            let s = WorkoutSet(order: order, weight: weight, reps: reps)
            s.completed = true
            return s
        }
        entry.sets = [set(0, 30, 8), set(1, 20, 6), set(2, nil, 5), set(3, 10, 0)]
        workout.exercises = [entry]
        container.mainContext.insert(workout)
        let session = ExerciseSession(workout: workout, entry: entry)
        #expect(ProgressMetric.leastAssistance.value(session, unit: .kg) == 20)
        entry.sets.append(set(4, 0, 5))
        #expect(ProgressMetric.leastAssistance.value(session, unit: .kg) == 0)
        withExtendedLifetime(container) {}
    }
}
