# V1Store fixture

`V1Store/` is a real SwiftData store written by the app's models exactly as they were at commit `a99a320`
(before versioning, before the `uuid` properties on `Workout` and `WorkoutSet`). It is the proof that
`AppMigrationPlan` (SchemaV1 to SchemaV2) opens stores shipped by earlier builds.

## How it was made

1. A temporary test (since deleted) ran against the unmodified models and built
   `ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(url: <dir>/default.store))`.
2. It inserted: finished workout "Push Day" (healthID 1111..., routineID 2222..., exercises `bench-press` with 3 sets
   and `custom-fixture` with 1 set), in-progress workout "Evening Workout" (`back-squat`, one uncompleted set),
   routine "Pull Day" (uuid 3333..., folder "Main", order 2, `deadlift` with 2 sets), `CustomExercise`
   "Fixture Curl" (id `custom-fixture`, archived, `weightedReps`, secondary `["forearms"]`), two `BodyMeasurement`s
   on 2026-11-29 (weight 82.5 from Health, waist 84) and one `ProgressPhoto` (note "front", 64 bytes of 0xAB).
3. It saved, then every produced file (`default.store`, `-wal`, `-shm`, `.default_SUPPORT`) was copied here.

## Rules

- Never regenerate this with newer models: it has to stay a V1 store.
- Tests must copy it to a temp folder before opening it (migration rewrites the files).
