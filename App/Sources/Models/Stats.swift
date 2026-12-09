import Foundation
import SwiftData

/// One exercise as done in one finished workout.
struct ExerciseSession: Identifiable {
    let workout: Workout
    let entry: WorkoutExercise
    var id: PersistentIdentifier { entry.persistentModelID }
    var date: Date { workout.startedAt }
    var sets: [WorkoutSet] { entry.orderedSets.filter(\.completed) }
    var bestOneRepMax: Double? { sets.compactMap(\.estimatedOneRepMax).max() }
    var volume: Double { sets.reduce(0) { $0 + $1.volume } }
}

struct ExerciseRecords {
    var heaviest: Double?
    var bestOneRepMax: Double?
    var bestSetVolume: Double?
    var mostReps: Int?
    var longestHold: Int?
    /// Metres.
    var longestDistance: Double?

    /// For assisted exercises `weight` is the assistance (more is easier), so it never counts as a weight record.
    init(sets: [WorkoutSet], tracking: Tracking) {
        let working = sets.filter { $0.completed && $0.kind != .warmup }
        if tracking != .assistedReps {
            heaviest = working.compactMap(\.weight).filter { $0 > 0 }.max()
            bestOneRepMax = working.compactMap(\.estimatedOneRepMax).max()
            bestSetVolume = working.map(\.volume).filter { $0 > 0 }.max()
        }
        mostReps = working.compactMap(\.reps).max()
        longestHold = working.compactMap(\.seconds).max()
        longestDistance = working.compactMap(\.distance).filter { $0 > 0 }.max()
    }
}

/// A record beaten in a workout.
struct PersonalRecord: Identifiable, Hashable {
    enum Kind: String {
        case heaviest = "Heaviest weight"
        case oneRepMax = "Best est. 1RM"
        case setVolume = "Best set volume"
        case reps = "Most reps"
        case hold = "Longest hold"
    }

    let exerciseID: String
    let kind: Kind
    let value: Double
    var id: String { "\(exerciseID)-\(kind.rawValue)" }
}

enum Stats {
    /// Finished sessions of an exercise, newest first.
    static func sessions(of exerciseID: String, in context: ModelContext) -> [ExerciseSession] {
        let descriptor = FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.exerciseID == exerciseID })
        let entries = (try? context.fetch(descriptor)) ?? []
        return entries
            .compactMap { entry in
                guard let workout = entry.workout, workout.isFinished else { return nil }
                return ExerciseSession(workout: workout, entry: entry)
            }
            .filter { !$0.sets.isEmpty }
            .sorted { $0.date > $1.date }
    }

    /// Completed sets from the most recent session before `date`, in order. Used for the "Previous" column.
    static func previousSets(of exerciseID: String, before date: Date, in context: ModelContext) -> [WorkoutSet] {
        sessions(of: exerciseID, in: context).first { $0.date < date }?.sets ?? []
    }

    /// Records this workout set, compared with every earlier session of the same exercises.
    static func newRecords(in workout: Workout, context: ModelContext, tracking: (String) -> Tracking) -> [PersonalRecord] {
        var records: [PersonalRecord] = []
        for entry in workout.orderedExercises {
            let earlier = sessions(of: entry.exerciseID, in: context).filter { $0.date < workout.startedAt }
            guard !earlier.isEmpty else { continue }   // first time doing it isn't a "record"
            let before = ExerciseRecords(sets: earlier.flatMap(\.sets), tracking: tracking(entry.exerciseID))
            let now = ExerciseRecords(sets: entry.sets, tracking: tracking(entry.exerciseID))
            func check(_ kind: PersonalRecord.Kind, _ new: Double?, _ old: Double?) {
                if let new, new > (old ?? 0) + 0.0001 { records.append(PersonalRecord(exerciseID: entry.exerciseID, kind: kind, value: new)) }
            }
            check(.heaviest, now.heaviest, before.heaviest)
            check(.oneRepMax, now.bestOneRepMax, before.bestOneRepMax)
            check(.setVolume, now.bestSetVolume, before.bestSetVolume)
            if now.heaviest == nil {
                check(.reps, now.mostReps.map(Double.init), before.mostReps.map(Double.init))
                check(.hold, now.longestHold.map(Double.init), before.longestHold.map(Double.init))
            }
        }
        return records
    }

    /// Exercises that set a new best (by `newRecords`' rules) in any of `workouts`, worked out in one pass over
    /// `history` (all finished workouts) with no database fetches: cheap enough to run while drawing a view.
    static func improvedExercises(in workouts: [Workout], history: [Workout],
                                  tracking: (String) -> Tracking) -> Set<String> {
        let wanted = Set(workouts.map(\.persistentModelID))
        guard !wanted.isEmpty else { return [] }
        struct Best { var heaviest = 0.0, oneRepMax = 0.0, setVolume = 0.0, reps = 0, hold = 0 }
        var best: [String: Best] = [:]
        var improved: Set<String> = []
        let ordered = history.filter(\.isFinished).sorted { $0.startedAt < $1.startedAt }
        var i = 0
        while i < ordered.count {
            // Workouts that started at the same moment only count as "earlier" for later ones.
            var j = i
            while j < ordered.count, ordered[j].startedAt == ordered[i].startedAt { j += 1 }
            let group = ordered[i..<j]
            for workout in group where wanted.contains(workout.persistentModelID) {
                for entry in workout.exercises {
                    guard let old = best[entry.exerciseID] else { continue }   // first time isn't a record
                    let now = ExerciseRecords(sets: entry.sets, tracking: tracking(entry.exerciseID))
                    func beats(_ new: Double?, _ old: Double) -> Bool { (new ?? 0) > old + 0.0001 }
                    if beats(now.heaviest, old.heaviest) || beats(now.bestOneRepMax, old.oneRepMax)
                        || beats(now.bestSetVolume, old.setVolume)
                        || (now.heaviest == nil && (beats(now.mostReps.map(Double.init), Double(old.reps))
                                                    || beats(now.longestHold.map(Double.init), Double(old.hold)))) {
                        improved.insert(entry.exerciseID)
                    }
                }
            }
            for workout in group {
                for entry in workout.exercises where entry.sets.contains(where: \.completed) {
                    let r = ExerciseRecords(sets: entry.sets, tracking: tracking(entry.exerciseID))
                    var b = best[entry.exerciseID] ?? Best()
                    b.heaviest = max(b.heaviest, r.heaviest ?? 0)
                    b.oneRepMax = max(b.oneRepMax, r.bestOneRepMax ?? 0)
                    b.setVolume = max(b.setVolume, r.bestSetVolume ?? 0)
                    b.reps = max(b.reps, r.mostReps ?? 0)
                    b.hold = max(b.hold, r.longestHold ?? 0)
                    best[entry.exerciseID] = b
                }
            }
            i = j
        }
        return improved
    }

    struct Week: Identifiable, Equatable {
        let start: Date
        var volume: Double = 0
        var workouts: Int = 0
        var duration: TimeInterval = 0
        var id: Date { start }
    }

    /// The last `count` calendar weeks, oldest first, including empty ones.
    static func weeks(_ workouts: [Workout], count: Int = 12, now: Date = .now, calendar: Calendar = .current,
                      volume: (Workout) -> Double = { _ in 0 }) -> [Week] {
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        var weeks = (0..<count).reversed().compactMap { offset in
            calendar.date(byAdding: .weekOfYear, value: -offset, to: thisWeek).map { Week(start: $0) }
        }
        for workout in workouts where workout.isFinished {
            guard let start = calendar.dateInterval(of: .weekOfYear, for: workout.startedAt)?.start,
                  let i = weeks.firstIndex(where: { $0.start == start }) else { continue }
            weeks[i].volume += volume(workout)
            weeks[i].workouts += 1
            weeks[i].duration += workout.duration
        }
        return weeks
    }

    /// Finished workouts, optionally only those started on or after `since`. A count query; no workouts are loaded.
    static func finishedCount(since: Date? = nil, in context: ModelContext) -> Int {
        let descriptor: FetchDescriptor<Workout>
        if let since {
            descriptor = FetchDescriptor(predicate: #Predicate<Workout> { $0.endedAt != nil && $0.startedAt >= since })
        } else {
            descriptor = FetchDescriptor(predicate: #Predicate<Workout> { $0.endedAt != nil })
        }
        return (try? context.fetchCount(descriptor)) ?? 0
    }

    /// "2 workouts and 1 routine", for the archive menu and the locked "Logged as" footer. Empty when unused.
    static func usageText(_ usage: (workouts: Int, routines: Int)) -> String {
        var parts: [String] = []
        if usage.workouts > 0 { parts.append("\(usage.workouts) workout\(usage.workouts == 1 ? "" : "s")") }
        if usage.routines > 0 { parts.append("\(usage.routines) routine\(usage.routines == 1 ? "" : "s")") }
        return parts.joined(separator: " and ")
    }

    /// Start of the calendar week containing `date`.
    static func weekStart(_ date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    private static func previousWeek(_ start: Date, calendar: Calendar) -> Date {
        weekStart(calendar.date(byAdding: .day, value: -1, to: start)!, calendar: calendar)
    }

    private static func nextWeek(_ start: Date, calendar: Calendar) -> Date {
        weekStart(calendar.date(byAdding: .day, value: 7, to: start)!, calendar: calendar)
    }

    private static func trainedWeeks(_ workouts: [Workout], calendar: Calendar) -> Set<Date> {
        Set(workouts.filter(\.isFinished).map { weekStart($0.startedAt, calendar: calendar) })
    }

    /// Consecutive weeks with at least one finished workout, ending this week, or last week if this week has none yet.
    static func streak(_ workouts: [Workout], now: Date = .now, calendar: Calendar = .current) -> Int {
        let trained = trainedWeeks(workouts, calendar: calendar)
        var week = weekStart(now, calendar: calendar)
        if !trained.contains(week) {
            week = previousWeek(week, calendar: calendar)
            if !trained.contains(week) { return 0 }
        }
        var count = 0
        while trained.contains(week) {
            count += 1
            week = previousWeek(week, calendar: calendar)
        }
        return count
    }

    /// Longest run of consecutive weeks with at least one finished workout, over all history.
    static func longestStreak(_ workouts: [Workout], calendar: Calendar = .current) -> Int {
        let sorted = trainedWeeks(workouts, calendar: calendar).sorted()
        var best = 0, run = 0
        var previous: Date?
        for week in sorted {
            if let previous, nextWeek(previous, calendar: calendar) == week { run += 1 } else { run = 1 }
            best = max(best, run)
            previous = week
        }
        return best
    }

    /// True unless a successful check found no use at all.
    static func isUsed(_ usage: (workouts: Int, routines: Int)?) -> Bool {
        guard let usage else { return true }
        return usage.workouts + usage.routines > 0
    }

    /// How many distinct workouts (finished or in progress) and routines use an exercise.
    /// Nil when either fetch fails: callers must then treat the exercise as used (archive, keep locked), never as unused.
    static func usage(of exerciseID: String, in context: ModelContext) -> (workouts: Int, routines: Int)? {
        guard let workoutEntries = try? context.fetch(FetchDescriptor<WorkoutExercise>(
                  predicate: #Predicate { $0.exerciseID == exerciseID })),
              let routineEntries = try? context.fetch(FetchDescriptor<RoutineExercise>(
                  predicate: #Predicate { $0.exerciseID == exerciseID })) else { return nil }
        let workouts = Set(workoutEntries.compactMap { $0.workout?.persistentModelID })
        let routines = Set(routineEntries.compactMap { $0.routine?.persistentModelID })
        return (workouts.count, routines.count)
    }

    /// Completed working sets per body-part group since `date`, counting the primary muscle.
    static func setsPerGroup(_ workouts: [Workout], catalog: ExerciseCatalog, since date: Date) -> [(MuscleGroup, Int)] {
        var counts: [MuscleGroup: Int] = [:]
        for workout in workouts where workout.isFinished && workout.startedAt >= date {
            for entry in workout.exercises {
                guard let info = catalog[entry.exerciseID] else { continue }
                counts[info.group, default: 0] += entry.sets.filter { $0.completed && $0.kind != .warmup }.count
            }
        }
        return MuscleGroup.allCases.map { ($0, counts[$0] ?? 0) }
    }
}

/// Everything the Profile screen shows, worked out in one pass over the finished workouts.
struct ProfileSummary: Equatable {
    var weeks: [Stats.Week]
    var streak: Int
    /// Already `max(longest, streak)`.
    var longestStreak: Int
    var workoutCount: Int
    /// Kilograms.
    var totalVolume: Double
    var totalDuration: TimeInterval

    @MainActor
    init(_ workouts: [Workout], catalog: ExerciseCatalog, bodyweight: Double, now: Date = .now, calendar: Calendar = .current) {
        // Each workout's volume is worked out once and used for both the chart and the total.
        var volumes: [PersistentIdentifier: Double] = [:]
        var total = 0.0
        for workout in workouts {
            let volume = workout.volume(catalog, bodyweight: bodyweight)
            volumes[workout.persistentModelID] = volume
            total += volume
        }
        weeks = Stats.weeks(workouts, now: now, calendar: calendar) { volumes[$0.persistentModelID] ?? 0 }
        streak = Stats.streak(workouts, now: now, calendar: calendar)
        longestStreak = max(Stats.longestStreak(workouts, calendar: calendar), streak)
        workoutCount = workouts.count
        totalVolume = total
        totalDuration = workouts.reduce(0) { $0 + $1.duration }
    }
}
