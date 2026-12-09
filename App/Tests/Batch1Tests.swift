import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import Lift

private final class Box { var value: Double? }

private let deDE = Locale(identifier: "de_DE")
private let enUS = Locale(identifier: "en_US")

@MainActor
private func makeContainer() throws -> ModelContainer {
    try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
}

@MainActor
private func info(_ id: String, _ tracking: Tracking = .weightReps) -> ExerciseInfo {
    let custom = CustomExercise(name: "X", equipment: "barbell", muscle: "chest", tracking: tracking, animationID: nil)
    custom.id = id
    return ExerciseInfo(custom: custom, animation: nil)
}

@Suite("Editable numbers")
struct EditableNumberTests {
    @Test func format() {
        #expect(EditableNumber.format(62.5, locale: deDE) == "62,5")
        #expect(EditableNumber.format(62.5, locale: enUS) == "62.5")
        #expect(EditableNumber.format(1250, locale: deDE) == "1250")
        #expect(EditableNumber.format(1250, locale: enUS) == "1250")
        #expect(EditableNumber.format(1250.5, locale: deDE) == "1250,5")
        #expect(EditableNumber.format(100, locale: enUS) == "100")
        #expect(EditableNumber.format(0.3333, locale: enUS) == "0.33")
        let arabic = EditableNumber.format(1250.5, locale: Locale(identifier: "ar_SA"))
        #expect(arabic.allSatisfy { ($0.isASCII && $0.isNumber) || $0 == "." })
    }

    @Test func parse() {
        #expect(EditableNumber.parse("62,5") == 62.5)
        #expect(EditableNumber.parse("62.5") == 62.5)
        #expect(EditableNumber.parse(" 62.5 ") == 62.5)
        #expect(EditableNumber.parse(".5") == 0.5)
        #expect(EditableNumber.parse("5.") == 5)
        #expect(EditableNumber.parse("1250") == 1250)
        for bad in ["", "–", "1.2.3", "1,2.5", "abc", "-3", "1e5"] {
            #expect(EditableNumber.parse(bad) == nil, "\(bad)")
        }
    }

    @Test func roundTrip() {
        for x in [0, 0.5, 2.25, 62.5, 100, 1250, 1250.75] as [Double] {
            #expect(EditableNumber.parse(EditableNumber.format(x, locale: deDE)) == x)
            #expect(EditableNumber.parse(EditableNumber.format(x, locale: enUS)) == x)
        }
    }
}

@Suite("Rest countdown")
struct RestCountdownTests {
    @Test func countdownRange() {
        let past = Date(timeIntervalSince1970: 1_000)
        let range = past.countdownRange(from: Date(timeIntervalSince1970: 2_000))
        #expect(range.lowerBound == past)
        #expect(range.upperBound == past)
        let now = Date(timeIntervalSince1970: 1_000)
        let future = Date(timeIntervalSince1970: 1_090)
        let ahead = future.countdownRange(from: now)
        #expect(ahead.lowerBound == now)
        #expect(ahead.upperBound == future)
    }
}

@MainActor
@Suite("Keypad")
struct KeypadTests {
    private func field(_ id: String, order: [Int], box: Box, decimals: Bool = true,
                       value: Double? = nil, alive: @escaping () -> Bool = { true }, completed: @escaping () -> Bool = { false },
                       complete: (() -> Void)? = nil) -> KeypadController.Field {
        box.value = value ?? box.value
        return KeypadController.Field(id: id, position: { order }, scrollID: id, title: "Set", unit: "kg", decimals: decimals, step: 2.5,
                               value: Binding(get: { box.value }, set: { box.value = $0 }), placeholder: { nil },
                               complete: complete, isCompleted: completed, isAlive: alive)
    }

    @Test func germanDecimals() {
        let pad = KeypadController(decimalSeparator: ",")
        let box = Box()
        let f = field("a", order: [0, 0, 0], box: box)
        pad.register(f)
        pad.focus(f)
        for k in ["6", "2", ".", "5"] { pad.key(k) }
        #expect(pad.text == "62,5")
        #expect(box.value == 62.5)

        let held = Box()
        let g = field("g", order: [0, 1, 0], box: held, value: 62.5)
        pad.register(g)
        pad.focus(g)
        #expect(pad.text == "62,5")
        pad.step(1)
        #expect(pad.text == "65")
        #expect(held.value == 65)
    }

    /// Focuses a fresh live field holding 40, then kills it.
    private func deadActive(_ pad: KeypadController, _ box: Box) -> (alive: () -> Bool, kill: () -> Void) {
        final class Flag { var alive = true }
        let flag = Flag()
        box.value = 40
        let f = field("dead", order: [0, 0, 0], box: box, alive: { flag.alive }, complete: {})
        pad.register(f)
        pad.focus(f)
        return ({ flag.alive }, { flag.alive = false })
    }

    @Test func deadFieldKeyIgnored() {
        let pad = KeypadController(decimalSeparator: "."), box = Box()
        let (_, kill) = deadActive(pad, box)
        kill()
        pad.key("5")
        #expect(box.value == 40)
        #expect(pad.active == nil)
    }

    @Test func deadFieldBackspaceIgnored() {
        let pad = KeypadController(decimalSeparator: "."), box = Box()
        let (_, kill) = deadActive(pad, box)
        kill()
        pad.backspace()
        #expect(box.value == 40)
        #expect(pad.active == nil)
    }

    @Test func deadFieldStepIgnored() {
        let pad = KeypadController(decimalSeparator: "."), box = Box()
        let (_, kill) = deadActive(pad, box)
        kill()
        pad.step(1)
        #expect(box.value == 40)
        #expect(pad.active == nil)
    }

    @Test func nextAndCompleteSkipDeadFields() {
        let pad = KeypadController(decimalSeparator: ".")
        let a = field("a", order: [0, 0, 0], box: Box(), complete: {})
        let b = field("b", order: [0, 1, 0], box: Box(), alive: { false }, complete: {})
        let c = field("c", order: [0, 2, 0], box: Box(), complete: {})
        for f in [a, b, c] { pad.register(f) }
        pad.focus(a)
        pad.next()
        #expect(pad.activeID == AnyHashable("c"))
        pad.focus(a)
        pad.completeSet()
        #expect(pad.activeID == AnyHashable("c"))
        // A dead active field closes the pad instead of navigating.
        var alive = true
        let d = field("d", order: [1, 0, 0], box: Box(), alive: { alive }, complete: {})
        pad.register(d)
        pad.focus(d)
        alive = false
        pad.completeSet()
        #expect(pad.active == nil)
        alive = true
        pad.focus(d)
        alive = false
        pad.next()
        #expect(pad.active == nil)
    }

    @Test func reRegisterSwapsCompleteClosure() {
        final class Log { var ran: [String] = [] }
        let log = Log()
        let pad = KeypadController(decimalSeparator: ".")
        let old = field("a", order: [0, 0, 0], box: Box(), complete: { log.ran.append("old") })
        pad.register(old)
        pad.focus(old)
        pad.register(field("a", order: [0, 0, 0], box: Box(), complete: { log.ran.append("new") }))
        pad.completeSet()
        #expect(log.ran == ["new"])
    }

    @Test func stepStartsFromCurrentPlaceholder() {
        final class Holder { var value: Double? = 50 }
        let holder = Holder()
        let box = Box()
        let pad = KeypadController(decimalSeparator: ".")
        let f = KeypadController.Field(id: "p", position: { [0, 0, 0] }, scrollID: "p", title: "Set", unit: "kg", decimals: true,
                                       step: 2.5, value: Binding(get: { box.value }, set: { box.value = $0 }),
                                       placeholder: { holder.value }, complete: nil, isCompleted: { false }, isAlive: { true })
        pad.register(f)
        pad.focus(f)
        holder.value = 100
        pad.step(1)
        #expect(box.value == 102.5)
    }

    @Test func reRegisterUpdatesOrder() {
        let pad = KeypadController(decimalSeparator: ".")
        let box = Box()
        pad.focus(field("a", order: [0, 0, 0], box: box))
        pad.register(field("a", order: [1, 0, 0], box: box))
        #expect(pad.current?.order == [1, 0, 0])
    }

    /// A reorder while the active row is scrolled away (unregistered) must not leave a stale position.
    @Test func positionFollowsReorder() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let workout = Workout(name: "W")
        context.insert(workout)
        func entry(_ id: String, _ order: Int) -> WorkoutExercise {
            let e = WorkoutExercise(exerciseID: id, order: order, restSeconds: 90)
            e.sets = [WorkoutSet(order: 0), WorkoutSet(order: 1)]
            return e
        }
        let a = entry("a", 0), b = entry("b", 1)
        workout.exercises = [a, b]
        let pad = KeypadController(decimalSeparator: ".")
        var fields: [String: KeypadController.Field] = [:]
        for e in [a, b] {
            for (i, set) in e.orderedSets.enumerated() {
                let slot = KeypadSlot(exerciseOrder: e.order, setIndex: i, title: "\(e.exerciseID)\(i)", equipment: nil,
                                      complete: { set.completed = true }, isCompleted: { set.completed }, currentPrevious: { nil })
                let meta = slot.meta(set, column: 0, unit: "kg", step: 2.5) { $0.weight }
                let box = Box()
                let f = KeypadController.Field(id: meta.id, position: meta.position, scrollID: meta.scrollID, title: meta.title,
                                               unit: "kg", decimals: true, step: 2.5,
                                               value: Binding(get: { box.value }, set: { box.value = $0 }), placeholder: { nil },
                                               complete: meta.complete, isCompleted: meta.isCompleted, isAlive: meta.isAlive)
                fields["\(e.exerciseID)\(i)"] = f
                pad.register(f)
            }
        }
        pad.focus(fields["a0"]!)
        pad.unregister(fields["a0"]!.id)   // the row scrolled off screen
        a.order = 1
        b.order = 0
        pad.completeSet()
        #expect(pad.active?.title == "a1")
        withExtendedLifetime(container) {}
    }
}

@MainActor
@Suite("Assisted records")
struct AssistedRecordTests {
    private func set(_ weight: Double, _ reps: Int) -> WorkoutSet {
        let s = WorkoutSet(order: 0, weight: weight, reps: reps)
        s.completed = true
        return s
    }

    @Test func assistedHasNoWeightRecords() {
        let assisted = ExerciseRecords(sets: [set(30, 8)], tracking: .assistedReps)
        #expect(assisted.heaviest == nil)
        #expect(assisted.bestOneRepMax == nil)
        #expect(assisted.bestSetVolume == nil)
        #expect(assisted.mostReps == 8)
        #expect(ExerciseRecords(sets: [set(30, 8)], tracking: .weightReps).heaviest == 30)
    }

    @Test func assistedRecordsOnlyForReps() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        var days: [Workout] = []
        for (i, (kg, reps)) in [(20.0, 8), (30.0, 8), (30.0, 10)].enumerated() {
            let w = Workout(name: "Day \(i)", startedAt: start.addingTimeInterval(Double(i) * 86_400))
            w.endedAt = w.startedAt.addingTimeInterval(3600)
            let entry = WorkoutExercise(exerciseID: "assisted-pull-up", order: 0, restSeconds: 90)
            entry.sets = [set(kg, reps)]
            w.exercises = [entry]
            context.insert(w)
            days.append(w)
        }
        try context.save()
        let assisted: (String) -> Tracking = { _ in .assistedReps }
        #expect(Stats.newRecords(in: days[1], context: context, tracking: assisted).isEmpty)
        #expect(Stats.newRecords(in: days[2], context: context, tracking: assisted).map(\.kind) == [.reps])
        #expect(Stats.improvedExercises(in: [days[1]], history: days, tracking: assisted).isEmpty)
        #expect(Stats.improvedExercises(in: [days[2]], history: days, tracking: assisted) == ["assisted-pull-up"])
    }
}

@MainActor
@Suite("Replace exercise")
struct ReplaceExerciseTests {
    private func makeSet(_ order: Int, done: Bool, rpe: Double? = nil) -> WorkoutSet {
        let s = WorkoutSet(order: order, weight: 100, reps: 5, seconds: 30, distance: 10, rpe: rpe)
        s.completed = done
        return s
    }

    private func setup(live: Bool, _ build: (Workout) -> Void) throws -> (Workout, WorkoutEditor, ModelContainer) {
        let container = try makeContainer()
        let workout = Workout(name: "W")
        container.mainContext.insert(workout)
        build(workout)
        return (workout, WorkoutEditor(workout: workout, context: container.mainContext, isLive: live), container)
    }

    private func entry(_ id: String, order: Int, group: Int? = nil, sets: [WorkoutSet]) -> WorkoutExercise {
        let e = WorkoutExercise(exerciseID: id, order: order, restSeconds: 120, supersetGroup: group)
        e.sets = sets
        return e
    }

    private func cleared(_ s: WorkoutSet) -> Bool {
        s.weight == nil && s.reps == nil && s.seconds == nil && s.distance == nil && s.rpe == nil
    }

    @Test func liveWithTickedSets() throws {
        var bench: WorkoutExercise!
        let (workout, editor, container) = try setup(live: true) { w in
            bench = entry("bench", order: 0, sets: [makeSet(0, done: true), makeSet(1, done: true), makeSet(2, done: true),
                                                    makeSet(3, done: false, rpe: 8)])
            w.exercises = [bench]
        }
        editor.replace(bench, with: info("fly"), previousTracking: .weightReps)
        let list = workout.orderedExercises
        #expect(list.map(\.exerciseID) == ["bench", "fly"])
        #expect(list[0].orderedSets.count == 3)
        #expect(list[0].orderedSets.allSatisfy { $0.completed && $0.weight == 100 && $0.reps == 5 })
        #expect(list[1].orderedSets.count == 1)
        #expect(list[1].orderedSets.allSatisfy { !$0.completed && cleared($0) })
        #expect(list[0].orderedSets.map(\.order) == [0, 1, 2])
        #expect(list[1].orderedSets.map(\.order) == [0])
        #expect(list.map(\.order) == [0, 1])
        #expect(list.allSatisfy { $0.restSeconds == 120 })
        withExtendedLifetime(container) {}
    }

    @Test func liveAllTicked() throws {
        var bench: WorkoutExercise!
        let (workout, editor, container) = try setup(live: true) { w in
            bench = entry("bench", order: 0, sets: [makeSet(0, done: true), makeSet(1, done: true)])
            w.exercises = [bench]
        }
        editor.replace(bench, with: info("fly"), previousTracking: .weightReps)
        let fly = try #require(workout.orderedExercises.last)
        #expect(fly.exerciseID == "fly")
        #expect(fly.sets.count == 1)
        #expect(fly.sets.allSatisfy { !$0.completed && cleared($0) })
        withExtendedLifetime(container) {}
    }

    @Test func liveNothingTicked() throws {
        var bench: WorkoutExercise!
        let (workout, editor, container) = try setup(live: true) { w in
            bench = entry("bench", order: 0, sets: [makeSet(0, done: false), makeSet(1, done: false, rpe: 9)])
            w.exercises = [bench]
        }
        editor.replace(bench, with: info("fly"), previousTracking: .weightReps)
        #expect(workout.exercises.count == 1)
        #expect(bench.exerciseID == "fly")
        #expect(bench.sets.count == 2)
        #expect(bench.sets.allSatisfy(cleared))
        withExtendedLifetime(container) {}
    }

    @Test func liveSuperset() throws {
        var a: WorkoutExercise!, b: WorkoutExercise!
        let (workout, editor, container) = try setup(live: true) { w in
            a = entry("a", order: 0, group: 1, sets: [makeSet(0, done: true)])
            b = entry("b", order: 1, group: 1, sets: [makeSet(0, done: false)])
            w.exercises = [a, b]
        }
        editor.replace(a, with: info("a2"), previousTracking: .weightReps)
        let list = workout.orderedExercises
        #expect(list.map(\.exerciseID) == ["a", "a2", "b"])
        #expect(list.allSatisfy { $0.supersetGroup == 1 })
        #expect(editor.isLastInSuperset(b))
        #expect(!editor.isLastInSuperset(list[1]))
        withExtendedLifetime(container) {}
    }

    @Test func notLiveSameTrackingKeepsValues() throws {
        var e: WorkoutExercise!
        let (_, editor, container) = try setup(live: false) { w in
            e = entry("bench", order: 0, sets: [makeSet(0, done: true), makeSet(1, done: true)])
            w.exercises = [e]
        }
        editor.replace(e, with: info("fly", .weightReps), previousTracking: .weightReps)
        #expect(e.exerciseID == "fly")
        #expect(e.sets.allSatisfy { $0.completed && $0.weight == 100 && $0.reps == 5 })
        withExtendedLifetime(container) {}
    }

    @Test func notLiveDifferentTrackingClears() throws {
        var e: WorkoutExercise!
        let (_, editor, container) = try setup(live: false) { w in
            e = entry("bench", order: 0, sets: [makeSet(0, done: true), makeSet(1, done: true)])
            w.exercises = [e]
        }
        editor.replace(e, with: info("plank", .duration), previousTracking: .weightReps)
        #expect(e.sets.allSatisfy { $0.completed && cleared($0) })

        var f: WorkoutExercise!
        let (_, editor2, container2) = try setup(live: false) { w in
            f = entry("bench", order: 0, sets: [makeSet(0, done: true)])
            w.exercises = [f]
        }
        editor2.replace(f, with: info("fly", .weightReps), previousTracking: nil)
        #expect(f.sets.allSatisfy { $0.completed && cleared($0) })
        withExtendedLifetime(container) {}
        withExtendedLifetime(container2) {}
    }
}

@MainActor
@Suite("History trophy")
struct TrophyTests {
    private func set(_ order: Int, _ weight: Double, _ reps: Int) -> WorkoutSet {
        let s = WorkoutSet(order: order, weight: weight, reps: reps)
        s.completed = true
        return s
    }

    private func rec(_ kind: PersonalRecord.Kind, _ value: Double) -> PersonalRecord {
        PersonalRecord(exerciseID: "x", kind: kind, value: value)
    }

    @Test func assistedRepsRecordMarksTheRepsSet() {
        let sets = [set(0, 40, 8), set(1, 20, 10)]
        #expect(WorkoutDetailView.trophySetIndex(records: [rec(.reps, 10)], sets: sets, tracking: .assistedReps) == 1)
    }

    @Test func repeatedExerciseDecidedPerEntry() {
        let records = [rec(.reps, 9), rec(.reps, 12)]
        let first = [set(0, 30, 9), set(1, 30, 7)]
        let second = [set(0, 20, 10), set(1, 20, 12)]
        let none = [set(0, 30, 8)]
        #expect(WorkoutDetailView.trophySetIndex(records: records, sets: first, tracking: .assistedReps) == 0)
        #expect(WorkoutDetailView.trophySetIndex(records: records, sets: second, tracking: .assistedReps) == 1)
        #expect(WorkoutDetailView.trophySetIndex(records: records, sets: none, tracking: .assistedReps) == nil)
    }

    @Test func weightedRepsRepeatedExerciseNoStrayRepsTrophy() {
        let records = [rec(.reps, 10)]
        #expect(WorkoutDetailView.trophySetIndex(records: records, sets: [set(0, 0, 10)], tracking: .weightedReps) == 0)
        #expect(WorkoutDetailView.trophySetIndex(records: records, sets: [set(0, 10, 10)], tracking: .weightedReps) == nil)
    }

    @Test func weightRecords() {
        let sets = [set(0, 60, 5), set(1, 100, 5), set(2, 80, 5)]
        let best = sets.compactMap(\.estimatedOneRepMax).max()!
        #expect(WorkoutDetailView.trophySetIndex(records: [rec(.oneRepMax, best)], sets: sets, tracking: .weightReps) == 1)
        #expect(WorkoutDetailView.trophySetIndex(records: [rec(.oneRepMax, best + 20)], sets: sets, tracking: .weightReps) == nil)
        #expect(WorkoutDetailView.trophySetIndex(records: [], sets: sets, tracking: .weightReps) == nil)
    }
}

@MainActor
@Suite("Complete set previous")
struct CurrentPreviousTests {
    @Test func slotPlaceholderFollowsDeletion() throws {
        let container = try makeContainer()
        let workout = Workout(name: "W")
        container.mainContext.insert(workout)
        let entry = WorkoutExercise(exerciseID: "bench", order: 0, restSeconds: 90)
        entry.sets = (0..<3).map { WorkoutSet(order: $0) }
        workout.exercises = [entry]
        let previous = (0..<3).map { WorkoutSet(order: $0, weight: Double(50 + $0 * 10), reps: 5) }
        let third = entry.orderedSets[2]
        let slot = KeypadSlot(exerciseOrder: 0, setIndex: 2, title: "t", equipment: nil, complete: {}, isCompleted: { false },
                              currentPrevious: { ExerciseLogSection.currentPrevious(for: third, in: entry, previous: previous) })
        let meta = slot.meta(third, column: 0, unit: "kg", step: 2.5) { $0.weight }
        #expect(meta.placeholderValue?() == 70)
        WorkoutEditor(workout: workout, context: container.mainContext, isLive: true).remove(entry.orderedSets[0], from: entry)
        #expect(meta.placeholderValue?() == 60)
        withExtendedLifetime(container) {}
    }

    @Test func followsDeletionOfAnEarlierSet() throws {
        let container = try makeContainer()
        let workout = Workout(name: "W")
        container.mainContext.insert(workout)
        let entry = WorkoutExercise(exerciseID: "bench", order: 0, restSeconds: 90)
        entry.sets = (0..<3).map { WorkoutSet(order: $0) }
        workout.exercises = [entry]
        let previous = (0..<3).map { WorkoutSet(order: $0, weight: Double(50 + $0 * 10), reps: 5) }
        let sets = entry.orderedSets
        #expect(ExerciseLogSection.currentPrevious(for: sets[2], in: entry, previous: previous)?.weight == 70)
        WorkoutEditor(workout: workout, context: container.mainContext, isLive: true).remove(sets[0], from: entry)
        #expect(ExerciseLogSection.currentPrevious(for: sets[2], in: entry, previous: previous)?.weight == 60)
        #expect(ExerciseLogSection.currentPrevious(for: sets[0], in: entry, previous: previous) == nil)
        withExtendedLifetime(container) {}
    }
}

@MainActor
@Suite("Edit session")
struct EditSessionTests {
    private func finishedWorkout(in context: ModelContext) throws -> Workout {
        let w = Workout(name: "Push", startedAt: Date(timeIntervalSince1970: 1_750_000_000))
        w.endedAt = w.startedAt.addingTimeInterval(3600)
        let e = WorkoutExercise(exerciseID: "bench", order: 0, restSeconds: 90)
        e.sets = (0..<2).map { i in
            let s = WorkoutSet(order: i, weight: 100, reps: 5)
            s.completed = true
            return s
        }
        w.exercises = [e]
        context.insert(w)
        try context.save()
        return w
    }

    private func fetchPush(_ context: ModelContext, name: String) throws -> Workout? {
        try context.fetch(FetchDescriptor<Workout>()).first { $0.name == name }
    }

    @Test func cancelSurvivesAnotherSave() throws {
        let container = try makeContainer()
        let main = container.mainContext
        let original = try finishedWorkout(in: main)
        let session = try #require(WorkoutEditSession(editing: original, container: container))
        session.workout.name = "Changed"
        let entry = try #require(session.workout.exercises.first)
        session.editor.remove(try #require(entry.orderedSets.first), from: entry)
        main.insert(Routine(name: "Other"))
        try main.save()
        session.discard()

        let fresh = ModelContext(container)
        let stored = try #require(try fetchPush(fresh, name: "Push"))
        #expect(stored.exercises.flatMap(\.sets).count == 2)
        #expect(try fetchPush(fresh, name: "Changed") == nil)
        #expect(original.name == "Push")
        #expect(original.exercises.flatMap(\.sets).count == 2)
    }

    /// Save writes onto the original main-context objects, so they change at once (no waiting for a context merge).
    @Test func mainContextObjectsSeeTheSave() throws {
        let container = try makeContainer()
        let main = container.mainContext
        let original = try finishedWorkout(in: main)
        let entry = try #require(original.orderedExercises.first)
        #expect(entry.orderedSets.map(\.weight) == [100, 100])
        let session = try #require(WorkoutEditSession(editing: original, container: container))
        session.workout.name = "Renamed"
        let copyEntry = try #require(session.workout.orderedExercises.first)
        let copySets = copyEntry.orderedSets
        copySets[0].weight = 120
        session.editor.remove(copySets[1], from: copyEntry)
        try session.save(durationMinutes: 30)

        #expect(original.name == "Renamed")
        #expect(original.endedAt == original.startedAt.addingTimeInterval(1800))
        let now = try #require(original.orderedExercises.first)
        #expect(now.sets.count == 1)
        #expect(now.orderedSets.first?.weight == 120)

        let fresh = ModelContext(container)
        let stored = try #require(try fetchPush(fresh, name: "Renamed"))
        #expect(stored.endedAt == stored.startedAt.addingTimeInterval(1800))
        #expect(stored.exercises.flatMap(\.sets).count == 1)
        #expect(stored.exercises.flatMap(\.sets).first?.weight == 120)
        #expect(!session.hasChanges)
    }

    @Test func saveAfterDeletionThrows() throws {
        let container = try makeContainer()
        let main = container.mainContext
        let original = try finishedWorkout(in: main)
        let session = try #require(WorkoutEditSession(editing: original, container: container))
        session.workout.name = "Renamed"
        main.delete(original)
        try main.save()
        #expect(throws: WorkoutEditSession.EditError.workoutGone) {
            try session.save(durationMinutes: 30)
        }
    }

    /// Other pending main-context work is flushed rather than lost, and Save still drops unticked sets and empty exercises.
    @Test func savePersistsPendingWorkAndDropsUnfinished() throws {
        let container = try makeContainer()
        let main = container.mainContext
        let original = try finishedWorkout(in: main)
        let session = try #require(WorkoutEditSession(editing: original, container: container))
        let copyEntry = try #require(session.workout.orderedExercises.first)
        session.editor.addSet(to: copyEntry)   // not live: starts ticked
        copyEntry.orderedSets.last?.completed = false
        let emptyEntry = WorkoutExercise(exerciseID: "squat", order: 1, restSeconds: 90)
        emptyEntry.sets = [WorkoutSet(order: 0)]
        session.workout.exercises.append(emptyEntry)
        main.insert(Routine(name: "Pending"))   // unrelated, unsaved
        try session.save(durationMinutes: 30)

        let fresh = ModelContext(container)
        let routines = try fresh.fetch(FetchDescriptor<Routine>())
        #expect(routines.contains { $0.name == "Pending" })
        let stored = try #require(try fetchPush(fresh, name: "Push"))
        #expect(stored.exercises.count == 1)
        #expect(stored.exercises.flatMap(\.sets).count == 2)
        #expect(stored.exercises.flatMap(\.sets).allSatisfy { $0.completed })
    }

    @Test func missingWorkoutReturnsNil() throws {
        let container = try makeContainer()
        let main = container.mainContext
        let original = try finishedWorkout(in: main)
        main.delete(original)
        try main.save()
        #expect(WorkoutEditSession(editing: original, container: container) == nil)
    }
}
