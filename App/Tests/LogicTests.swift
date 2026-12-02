import Foundation
import SwiftData
import Testing
@testable import Lift

@Suite("Next-weight suggestions")
struct ProgressionTests {
    func s(_ w: Double, _ r: Int, rpe: Double? = nil, failure: Bool = false) -> SetSample {
        SetSample(weight: w, reps: r, rpe: rpe, isFailure: failure)
    }

    @Test func allRepsHitAddsWeight() throws {
        let next = try #require(Progression.suggest(last: [s(80, 5), s(80, 5), s(80, 5)], tracking: .weightReps,
                                                    equipment: "barbell", unit: .kg))
        #expect(next.kind == .increase)
        #expect(next.weight == 82.5)
        #expect(next.reps == 5)
    }

    @Test func oneRepShortStillCounts() throws {
        let next = try #require(Progression.suggest(last: [s(80, 8), s(80, 8), s(80, 7)], tracking: .weightReps,
                                                    equipment: "barbell", unit: .kg))
        #expect(next.kind == .increase)
    }

    @Test func repsDroppingHoldsWeight() throws {
        let next = try #require(Progression.suggest(last: [s(80, 8), s(80, 6), s(80, 5)], tracking: .weightReps,
                                                    equipment: "barbell", unit: .kg))
        #expect(next.kind == .repeatWeight)
        #expect(next.weight == 80)
        #expect(next.reps == 8)
    }

    @Test func highRPEOrFailureHolds() throws {
        let hard = try #require(Progression.suggest(last: [s(100, 3, rpe: 10)], tracking: .weightReps,
                                                    equipment: "barbell", unit: .kg))
        #expect(hard.kind == .repeatWeight)
        let failed = try #require(Progression.suggest(last: [s(100, 3), s(100, 3, failure: true)], tracking: .weightReps,
                                                      equipment: "barbell", unit: .kg))
        #expect(failed.kind == .repeatWeight)
    }

    @Test func moderateRPEStillHoldsAbove8Point5() throws {
        let next = try #require(Progression.suggest(last: [s(60, 8, rpe: 9), s(60, 8, rpe: 9)], tracking: .weightReps,
                                                    equipment: "barbell", unit: .kg))
        #expect(next.kind == .repeatWeight)
    }

    @Test func onlyTopWeightSetsCount() throws {
        // Back-off set at a lighter weight with fewer reps shouldn't block progress.
        let next = try #require(Progression.suggest(last: [s(100, 5), s(100, 5), s(80, 3)], tracking: .weightReps,
                                                    equipment: "barbell", unit: .kg))
        #expect(next.kind == .increase)
        #expect(next.weight == 102.5)
    }

    @Test func incrementsFollowEquipmentAndUnit() {
        #expect(Progression.increment(equipment: "dumbbell", unit: .kg) == 2)
        #expect(Progression.increment(equipment: "kettlebell", unit: .kg) == 4)
        #expect(abs(WeightUnit.lb.fromKg(Progression.increment(equipment: "barbell", unit: .lb)) - 5) < 0.001)
    }

    @Test func bodyweightAddsARep() throws {
        let next = try #require(Progression.suggest(last: [s(0, 10), s(0, 10), s(0, 9)], tracking: .reps,
                                                    equipment: "bodyweight", unit: .kg))
        #expect(next.kind == .addRep)
        #expect(next.reps == 11)
        #expect(next.weight == nil)
    }

    @Test func nothingToGoOn() {
        #expect(Progression.suggest(last: [], tracking: .weightReps, equipment: "barbell", unit: .kg) == nil)
        #expect(Progression.suggest(last: [s(0, 0)], tracking: .weightReps, equipment: "barbell", unit: .kg) == nil)
        #expect(Progression.suggest(last: [s(0, 30)], tracking: .duration, equipment: "bodyweight", unit: .kg) == nil)
    }
}

@Suite("Muscle load and recovery")
struct MuscleLoadTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func entry(hoursAgo: Double, _ muscle: String, _ secondary: [String] = []) -> MuscleLoad.Entry {
        MuscleLoad.Entry(date: now.addingTimeInterval(-hoursAgo * 3600), muscle: muscle, secondary: secondary)
    }

    @Test func setsCountPrimaryFullAndSecondaryHalf() {
        let entries = [entry(hoursAgo: 10, "chest", ["triceps"]), entry(hoursAgo: 10, "chest", ["triceps"]),
                       entry(hoursAgo: 24 * 9, "chest")]
        let sets = MuscleLoad.sets(entries, since: now.addingTimeInterval(-7 * 86400), now: now)
        #expect(sets["chest"] == 2)
        #expect(sets["triceps"] == 1)
    }

    @Test func recoveryDropsAfterTrainingAndComesBack() {
        let hard = (0..<8).map { _ in entry(hoursAgo: 1, "quadriceps") }
        let fresh = MuscleLoad.recovery(hard, now: now)["quadriceps"] ?? 1
        #expect(fresh < 0.15)

        let later = (0..<8).map { _ in entry(hoursAgo: 72, "quadriceps") }
        let recovered = MuscleLoad.recovery(later, now: now)["quadriceps"] ?? 1
        #expect(recovered > 0.8)
        #expect(MuscleLoad.recovery(hard, now: now)["biceps"] == nil)
    }
}

@Suite("Calculators")
struct CalculatorTests {
    @Test func platesPerSide() {
        let load = PlateMath.perSide(target: 102.5, bar: 20, unit: .kg)
        #expect(load.plates == [25, 15, 1.25])
        #expect(load.remainder < 0.001)
        #expect(PlateMath.perSide(target: 20, bar: 20, unit: .kg).plates.isEmpty)
        let lb = PlateMath.perSide(target: 225, bar: 45, unit: .lb)
        #expect(lb.plates == [45, 45])
    }

    @Test func unreachableTargetReportsRemainder() {
        let load = PlateMath.perSide(target: 61, bar: 20, unit: .kg)
        #expect(abs(load.remainder - 1) < 0.001)
    }

    @Test func warmupsAreLoadableAndIncreasing() {
        let sets = WarmupView.warmups(working: 100, bar: 20, unit: .kg, usesBar: true)
        #expect(sets.map(\.weight) == [20, 40, 60, 80])
        #expect(sets.map(\.reps) == [10, 5, 3, 2])
        #expect(WarmupView.warmups(working: 20, bar: 20, unit: .kg, usesBar: true).isEmpty)
        let dumbbell = WarmupView.warmups(working: 30, bar: 0, unit: .kg, usesBar: false)
        #expect(dumbbell.first?.weight == 12.5)
    }
}

@MainActor
@Suite("Records")
struct RecordTests {
    /// The calendar's one-pass record count agrees with the per-workout database version.
    @Test func onePassMatchesPerWorkoutRecords() throws {
        let container = try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        // Squat goes 100, 100, 105 (record), 102; bench 80 then 77.5; a plank hold improves; deadlift is new on day 4.
        let plan: [[(String, Double?, Int?, Int?)]] = [
            [("back-squat", 100, 5, nil), ("bench-press", 80, 5, nil), ("plank", nil, nil, 60)],
            [("back-squat", 100, 5, nil), ("bench-press", 77.5, 5, nil)],
            [("back-squat", 105, 5, nil), ("plank", nil, nil, 75)],
            [("back-squat", 102, 5, nil), ("deadlift", 140, 3, nil)],
        ]
        var workouts: [Workout] = []
        for (day, exercises) in plan.enumerated() {
            let w = Workout(name: "Day \(day)", startedAt: start.addingTimeInterval(Double(day) * 86_400))
            w.endedAt = w.startedAt.addingTimeInterval(3600)
            w.exercises = exercises.enumerated().map { i, e in
                let entry = WorkoutExercise(exerciseID: e.0, order: i, restSeconds: 90)
                let set = WorkoutSet(order: 0, weight: e.1, reps: e.2, seconds: e.3)
                set.completed = true
                entry.sets = [set]
                return entry
            }
            context.insert(w)
            workouts.append(w)
        }
        try context.save()
        let slow = Set(workouts.flatMap { Stats.newRecords(in: $0, context: context, tracking: { _ in .weightReps }).map(\.exerciseID) })
        #expect(Stats.improvedExercises(in: workouts, history: workouts, tracking: { _ in .weightReps }) == slow)
        #expect(slow == ["back-squat", "plank"])
        #expect(Stats.improvedExercises(in: [workouts[3]], history: workouts, tracking: { _ in .weightReps }).isEmpty)
    }
}
