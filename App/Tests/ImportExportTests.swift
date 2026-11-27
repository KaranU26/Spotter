import Foundation
import SwiftData
import Testing
@testable import Lift

@MainActor
@Suite("CSV")
struct CSVTests {
    @Test func quotedFieldsRoundTrip() {
        let rows = [["a", "b, with comma", "c \"quoted\""], ["line\nbreak", "", "x"]]
        #expect(CSV.parse(CSV.encode(rows)) == rows)
    }

    @Test func detectsSemicolons() {
        #expect(CSV.delimiter(for: "Date;Workout Name;Exercise Name\n1;2;3") == ";")
        #expect(CSV.delimiter(for: "title,start_time\n") == ",")
    }

    @Test func handlesCRLF() {
        #expect(CSV.parse("a,b\r\nc,d\r\n") == [["a", "b"], ["c", "d"]])
    }
}

@MainActor
@Suite("Import")
struct ImportTests {
    let strong = """
    Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE
    2025-03-04 18:01:12,"Push",1h 5m,"Bench Press (Barbell)",W,40,10,0,0,"","Felt good",
    2025-03-04 18:01:12,"Push",1h 5m,"Bench Press (Barbell)",1,80,5,0,0,"","Felt good",8
    2025-03-04 18:01:12,"Push",1h 5m,"Bench Press (Barbell)",2,80,5,0,0,"","Felt good",8.5
    2025-03-04 18:01:12,"Push",1h 5m,"Rest Timer",3,0,0,0,90,"","",
    2025-03-04 18:01:12,"Push",1h 5m,"Triceps Pushdown (Cable - Straight Bar)",1,30,12,0,0,"","",
    2025-03-06 07:30:00,"Legs",45m,"Squat (Barbell)",1,100,5,0,0,"","",
    2025-03-06 07:30:00,"Legs",45m,"Plank",1,0,0,0,60,"","",
    """

    @Test func parsesStrong() throws {
        let result = try WorkoutImporter.parse(strong, unit: .kg)
        #expect(result.source == .strong)
        #expect(result.workouts.count == 2)
        let push = result.workouts[0]
        #expect(push.name == "Push")
        #expect(push.notes == "Felt good")
        #expect(push.end.timeIntervalSince(push.start) == 65 * 60)
        #expect(push.exercises.map(\.name) == ["Bench Press (Barbell)", "Rest Timer", "Triceps Pushdown (Cable - Straight Bar)"])
        #expect(push.exercises[0].sets.map(\.kind) == [.warmup, .normal, .normal])
        #expect(push.exercises[0].sets[2].rpe == 8.5)
        #expect(result.workouts[1].exercises[1].sets[0].seconds == 60)
        #expect(result.workouts[1].exercises[1].sets[0].weightKg == nil)
    }

    @Test func strongPoundsConvert() throws {
        let result = try WorkoutImporter.parse(strong, unit: .lb)
        let kg = try #require(result.workouts[0].exercises[0].sets[1].weightKg)
        #expect(abs(kg - 36.287) < 0.01)
    }

    @Test func strongSemicolonsAndCommaDecimals() throws {
        let text = "Date;Workout Name;Duration;Exercise Name;Set Order;Weight;Reps\n2025-03-04 18:00:00;Push;50m;Bench Press (Barbell);1;62,5;8\n"
        let result = try WorkoutImporter.parse(text, unit: .kg)
        #expect(result.workouts[0].exercises[0].sets[0].weightKg == 62.5)
    }

    @Test func parsesHevy() throws {
        let text = """
        "title","start_time","end_time","description","exercise_title","superset_id","exercise_notes","set_index","set_type","weight_kg","reps","distance_km","duration_seconds","rpe"
        "Upper","4 Mar 2025, 18:00","4 Mar 2025, 19:05","","Bench Press (Barbell)",,"",0,"warmup",40,10,,,
        "Upper","4 Mar 2025, 18:00","4 Mar 2025, 19:05","","Bench Press (Barbell)",,"",1,"normal",80,5,,,8
        "Upper","4 Mar 2025, 18:00","4 Mar 2025, 19:05","","Pull Up",0,"",0,"normal",0,10,,,
        "Upper","4 Mar 2025, 18:00","4 Mar 2025, 19:05","","Lateral Raise (Dumbbell)",0,"",0,"dropset",8,15,,,
        """
        let result = try WorkoutImporter.parse(text, unit: .kg)
        #expect(result.source == .hevy)
        #expect(result.workouts.count == 1)
        let w = result.workouts[0]
        #expect(w.end.timeIntervalSince(w.start) == 65 * 60)
        #expect(w.exercises.count == 3)
        #expect(w.exercises[1].superset == 0)
        #expect(w.exercises[2].sets[0].kind == .drop)
        #expect(w.exercises[1].sets[0].reps == 10)
    }

    @Test func rejectsOtherFiles() {
        #expect(throws: ImportError.self) { try WorkoutImporter.parse("name,age\nBob,3\n", unit: .kg) }
    }

    @Test func durations() {
        #expect(WorkoutImporter.duration("1h 5m") == 3900)
        #expect(WorkoutImporter.duration("45m") == 2700)
        #expect(WorkoutImporter.duration("1h") == 3600)
        #expect(WorkoutImporter.duration("3900") == 3900)
    }
}

@MainActor
@Suite("Exercise matching")
struct MatcherTests {
    let catalog = ExerciseCatalog()

    @Test(arguments: [
        ("Bench Press (Barbell)", "bench-press"),
        ("Bench Press (Dumbbell)", "dumbbell-bench-press"),
        ("Incline Bench Press (Barbell)", "incline-bench-press"),
        ("Squat (Barbell)", "back-squat"),
        ("Front Squat (Barbell)", "front-squat"),
        ("Deadlift (Barbell)", "deadlift"),
        ("Romanian Deadlift (Dumbbell)", "dumbbell-romanian-deadlift"),
        ("Bicep Curl (Barbell)", "barbell-curl"),
        ("Bicep Curl (Dumbbell)", "dumbbell-curl"),
        ("Hammer Curl (Dumbbell)", "hammer-curl"),
        ("Triceps Pushdown (Cable - Straight Bar)", "triceps-pushdown"),
        ("Lat Pulldown (Cable)", "lat-pulldown"),
        ("Seated Row (Cable)", "seated-cable-row"),
        ("Lateral Raise (Dumbbell)", "lateral-raise"),
        ("Lateral Raise (Cable)", "cable-lateral-raise"),
        ("Pull Up", "pull-up"),
        ("Pull Up (Weighted)", "weighted-pull-up"),
        ("Pull Up (Assisted)", "assisted-pull-up"),
        ("Chin Up", "chin-up"),
        ("Leg Press", "leg-press"),
        ("Leg Extension (Machine)", "leg-extension"),
        ("Face Pull (Cable)", "face-pull"),
        ("Kettlebell Swing", "kettlebell-swing"),
        ("Skullcrusher (Barbell)", "skull-crusher"),
        ("Plank", "plank"),
        ("Overhead Press (Barbell)", "overhead-press"),
        ("Hip Thrust (Barbell)", "barbell-hip-thrust"),
    ])
    func matches(name: String, id: String) {
        #expect(ExerciseMatcher.match(name, in: catalog.exercises) == id)
    }

    @Test func unknownNamesDontMatch() {
        #expect(ExerciseMatcher.match("Running", in: catalog.exercises) == nil)
        #expect(ExerciseMatcher.match("Bicep Curl", in: catalog.exercises) == nil)   // barbell, dumbbell or cable?
        #expect(ExerciseMatcher.equipment(for: "Arnold Press (Dumbbell)") == "dumbbell")
    }
}

@MainActor
@Suite("Export and re-import")
struct RoundTripTests {
    @Test func exportReadsBackIdentically() throws {
        let container = try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let catalog = ExerciseCatalog()

        let start = Date(timeIntervalSince1970: 1_750_000_000)
        let workout = Workout(name: "Pull, \"heavy\"", startedAt: start)
        workout.endedAt = start.addingTimeInterval(3000)
        workout.notes = "Notes, with comma"
        let row = WorkoutExercise(exerciseID: "barbell-row", order: 0, restSeconds: 90, supersetGroup: 1)
        row.sets = [WorkoutSet(order: 0, kind: .warmup, weight: 40, reps: 10), WorkoutSet(order: 1, weight: 72.5, reps: 8, rpe: 8.5)]
        let plank = WorkoutExercise(exerciseID: "plank", order: 1, restSeconds: 60)
        plank.sets = [WorkoutSet(order: 0, seconds: 75)]
        for s in row.sets + plank.sets { s.completed = true }
        workout.exercises = [row, plank]
        context.insert(workout)

        let csv = WorkoutExporter.csv([workout], catalog: catalog)
        let result = try WorkoutImporter.parse(csv, unit: .kg)
        let back = try #require(result.workouts.first)
        #expect(back.name == "Pull, \"heavy\"")
        #expect(back.notes == "Notes, with comma")
        #expect(back.start == start)
        #expect(back.end == start.addingTimeInterval(3000))
        #expect(back.exercises.map(\.name) == ["Barbell Row", "Plank"])
        #expect(back.exercises[0].superset == 1)
        #expect(back.exercises[0].sets == [ImportedSet(kind: .warmup, weightKg: 40, reps: 10),
                                           ImportedSet(weightKg: 72.5, reps: 8, rpe: 8.5)])
        #expect(back.exercises[1].sets == [ImportedSet(seconds: 75)])

        // Importing it again is recognised as the same workout.
        #expect(ImportCommit.duplicates(in: result, context: context) == [0])
        let mapping = Dictionary(uniqueKeysWithValues: result.exerciseNames.map { ($0, ExerciseMatcher.match($0, in: catalog.exercises)) })
        #expect(mapping["Barbell Row"] == "barbell-row")
        let outcome = ImportCommit.save(result, mapping: mapping, context: context, catalog: catalog)
        #expect(outcome.duplicates == 1)
        #expect(outcome.workouts == 0)
    }
}
