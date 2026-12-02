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

    struct Week: Identifiable {
        let start: Date
        var volume: Double = 0
        var workouts: Int = 0
        var duration: TimeInterval = 0
        var id: Date { start }
    }

    /// The last `count` calendar weeks, oldest first, including empty ones.
    static func weeks(_ workouts: [Workout], count: Int = 12, now: Date = .now,
                      volume: (Workout) -> Double = { _ in 0 }) -> [Week] {
        let calendar = Calendar.current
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

    /// Consecutive weeks (ending this week or last) with at least one workout.
    static func streak(_ workouts: [Workout]) -> Int {
        let weeks = weeks(workouts, count: 104)
        var streak = 0
        var started = false
        for week in weeks.reversed() {
            if week.workouts > 0 {
                streak += 1
                started = true
            } else if started || week.start != weeks.last?.start {
                break
            }
        }
        return streak
    }

    /// The longest run of consecutive weeks with at least one workout, over the last ten years.
    static func longestStreak(_ workouts: [Workout]) -> Int {
        var best = 0, run = 0
        for week in weeks(workouts, count: 520) {
            run = week.workouts > 0 ? run + 1 : 0
            best = max(best, run)
        }
        return best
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
