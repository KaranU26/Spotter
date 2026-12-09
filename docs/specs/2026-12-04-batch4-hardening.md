# Batch 4: hardening and the remaining audit items

Spotter (code name Lift), iOS 26.1, Swift 6, default MainActor isolation, SwiftUI + SwiftData, StickKit Metal package.
Branch `fixes/batch-1-2`, base commit `a99a320` (batch 3). Work in the working tree; **do not commit, stash, reset or
switch branches.**

To review the whole change without touching the real index:

```
I=$(mktemp); cp .git/index "$I"; GIT_INDEX_FILE="$I" git add -A; GIT_INDEX_FILE="$I" git diff --cached --stat HEAD -- . ':(exclude)docs'; rm "$I"
```

(drop `--stat` for the full diff).

## Goal

1. The app can never crash on launch because the database won't open. It shows a recovery screen instead.
2. The SwiftData models are versioned (`SchemaV1` frozen, `SchemaV2` current) with a migration plan, proved against a
   real store written by today's code.
3. Workouts and sets get stable stored UUIDs. Rows, keypad fields and the rest-timer row stop being keyed by
   `persistentModelID`, which changes the first time a new set is saved.
4. Apple Health saves can't create duplicates (in-flight guard, Health ID persisted immediately, sync identifier).
5. Live Activity calls run in order; a new activity is never ended by its own start; the Lock Screen stops showing a
   finished rest.
6. The widget no longer clears this week's totals after a time-zone change (the bug deferred from batch 2).
7. UI audit leftovers: H9 (3D demos with Reduce Motion / no pause), H10 (photo viewer in light mode), M1 (app ignores
   system dark mode), M13 (Reduce Motion gaps), remaining contrast and hit-target gaps.

## Decisions already made by the user

- **Recovery screen:** shows the error with **Try again**, **Share database files**, and a confirmed **Start fresh** that
  *moves* the old files into a dated backup folder (nothing deleted) and opens an empty database.
- **3D demos:** every demo gets a play/pause button. With Reduce Motion on, demos start paused on the exercise's still
  pose. The choice applies to that view only (no app-wide setting).

## Non-goals (do not do these)

- iCloud sync, CSV changes, any new feature not listed here.
- Widget colours/appearance (audit M4) beyond the weekday-label opacity in §F.
- Dynamic Type, VoiceOver work (M6–M10), L-items, the swipe-action tint at `DataTransferViews.swift:212`, the height of
  `SystemNumberField` text fields.
- Replacing the App Group ID `group.com.example.lift` (the user does that).
- Any change to the meaning of existing stored properties. The **only** schema change is the two new optional `uuid`
  properties in §B.
- No `@Attribute(.unique)` anywhere.

## User-visible behaviour after this batch

| Situation | Before | After |
|---|---|---|
| Database can't be opened (corrupt store, failed migration) | `fatalError`, crash on every launch | Recovery screen: error text, Try again, Share database files, Start fresh |
| Typing into a newly added set when autosave fires | Row rebuilt, keypad highlight lost | Row and field keep their identity |
| App killed right after Finish with Health on | Possible duplicate Health workout later | No duplicate; Health de-duplicates by sync identifier |
| Starting a workout under load | Live Activity could be ended immediately | Always starts |
| Lock Screen after rest ends while app suspended | Keeps "Rest 0:00" | Switches back to the exercise line at rest end |
| Widget after flying Toronto → Vancouver mid-week | Week totals and dots cleared | Kept; dots re-anchored to local days |
| Reduce Motion on, any 3D demo | Loops forever, no pause | Starts paused on the still pose; play/pause button |
| Reduce Motion off, any 3D demo | No way to stop it | Play/pause button |
| Fresh install / never chose appearance | Always light | Follows the system (Auto) |
| Progress photo viewer in light mode | Near-black title/captions on black | Forced dark: readable |

---

## A. Database opening, recovery screen

### A1. New file `App/Sources/Models/Database.swift`

```swift
import Foundation
import SwiftData

/// Why the database couldn't be opened. Shown on the recovery screen.
struct DatabaseFailure: Error {
    let summary: String      // one plain sentence, e.g. "The workout database couldn't be opened."
    let details: String      // String(describing: error), for "Show details" / copying
}

@MainActor
enum Database {
    /// Where SwiftData keeps the store by default (Application Support/default.store). Tests assert this equals
    /// `ModelConfiguration().url`, so the explicit URL below never moves an existing user's store.
    static var defaultStoreURL: URL { URL.applicationSupportDirectory.appending(path: "default.store") }

    /// The current schema.
    static var schema: Schema { Schema(versionedSchema: SchemaV2.self) }

    /// Opens (creating or migrating) the store at `url`.
    /// 1. With the migration plan (`AppMigrationPlan`).
    /// 2. If that throws, once more without a plan, exactly as the app did before versioning (SwiftData's automatic
    ///    lightweight migration). This is the safety net if a store's model hash doesn't match `SchemaV1`.
    /// 3. If both throw, `.failure` with the *first* error's details plus the second's.
    static func open(url: URL = defaultStoreURL) -> Result<ModelContainer, DatabaseFailure>
}
```

- Both attempts use `ModelConfiguration(schema: schema, url: url)`.
- Attempt 1: `try ModelContainer(for: schema, migrationPlan: AppMigrationPlan.self, configurations: config)`.
- Attempt 2: `try ModelContainer(for: schema, configurations: config)`.
- Log each failure with `print("⚠️ …")` (same style as `saveOrLog`).
- **DEBUG-only simulation:** `#if DEBUG`, if `Database.simulateFailure` is true, return
  `.failure(DatabaseFailure(summary: "Simulated failure (debug).", details: "-simulateDatabaseFailure"))` without
  touching the disk. `static var simulateFailure = ProcessInfo.processInfo.arguments.contains("-simulateDatabaseFailure")`
  (DEBUG only). `AppServices.retry()` and `AppServices.startFresh()` set it to `false` first, and `startFresh()` does
  **not** move any files while it was simulating. This lets the user see the screen without risking dev data.

### A2. New file `App/Sources/Models/DatabaseFiles.swift`

```swift
import Foundation

/// The files that make up a SwiftData store, and moving/archiving them for the recovery screen.
nonisolated enum DatabaseFiles {
    /// Existing items for the store at `storeURL`: the store itself, "-wal", "-shm" and the external-storage folder
    /// ".<name without extension>_SUPPORT" (".default_SUPPORT" for default.store). Only those that exist.
    static func items(for storeURL: URL) -> [URL]

    /// Moves `items(for:)` into `<store directory>/Recovered/<yyyy-MM-dd-HHmmss>/` (POSIX locale, the given time zone)
    /// and returns that folder. Throws if nothing exists to move or a move fails (moves already done stay done; the
    /// error message names the file that failed).
    static func moveAside(storeURL: URL, now: Date = .now, timeZone: TimeZone = .current) throws -> URL

    /// Copies `items` into a temporary folder named "Spotter database <yyyy-MM-dd HHmm>", zips it with
    /// `NSFileCoordinator.coordinate(readingItemAt:options: .forUploading)` and copies the zip to
    /// `FileManager.default.temporaryDirectory/Spotter database <yyyy-MM-dd HHmm>.zip` (replacing an older one).
    /// Returns the zip URL. Throws if `items` is empty.
    static func archive(_ items: [URL], now: Date = .now, timeZone: TimeZone = .current) throws -> URL

    /// Backup folders made by `moveAside` next to `storeURL`, newest first.
    static func recoveredBackups(storeURL: URL) -> [URL]
}
```

### A3. `App/Sources/LiftApp.swift`: replace `AppServices`

```swift
@MainActor
enum AppServices {
    struct Services {
        let container: ModelContainer
        let catalog: ExerciseCatalog
        let session: WorkoutSession
    }
    enum State {
        case ready(Services)
        case failed(DatabaseFailure)
    }

    /// Opened on first use (by the app or by a Siri / Shortcuts action).
    private(set) static var state: State = load()

    /// Nil while the database can't be opened.
    static var current: Services? { if case .ready(let s) = state { s } else { nil } }

    /// Tries again. Returns the new state (unchanged if already ready).
    @discardableResult static func retry() -> State

    /// Moves the current store aside (`DatabaseFiles.moveAside`) and opens a fresh one. Throws if the move fails;
    /// `state` is then unchanged.
    @discardableResult static func startFresh() throws -> State

    private static func load() -> State
}
```

`load()` on success, in this order: `StableIDs.backfill(container.mainContext)` (§B3), then the existing catalog
setup (`ExerciseCatalog()`, `reloadCustom`, `BodyWeight.migrateSetting`), then `WorkoutSession(context:catalog:)`.

`LiftApp`:

```swift
@main
struct LiftApp: App {
    @State private var state = AppServices.state
    @AppStorage(AppearanceMode.key) private var appearance: AppearanceMode = AppearanceMode.defaultValue

    init() { Appearance.apply(); DataRevision.shared.start() }

    var body: some Scene {
        WindowGroup {
            Group {
                switch state {
                case .ready(let services):
                    RootView()
                        .environment(services.catalog)
                        .environment(services.session)
                        .environment(DataRevision.shared)
                        .modelContainer(services.container)
                case .failed(let failure):
                    DatabaseRecoveryView(failure: failure) { state = $0 }
                }
            }
            .tint(Theme.chalk)
            .preferredColorScheme(appearance.scheme)
        }
    }
}
```

The `.modelContainer` moves from the scene to the view (same container).

### A4. `App/Sources/Intents/LiftIntents.swift`

- New `nonisolated struct DatabaseUnavailableError: Error, CustomLocalizedStringResourceConvertible` with
  `localizedStringResource = "Spotter can't open your workouts right now. Open the app to fix it."`
- `RoutineQuery.all()`: `guard let services = AppServices.current else { return [] }`.
- `StartWorkoutIntent`, `LogBodyWeightIntent`, `WeeklySummaryIntent`: `guard let services = AppServices.current else
  { throw DatabaseUnavailableError() }`, then use `services.container.mainContext`, `services.session`,
  `services.catalog`.
- No other `AppServices.container` / `.catalog` / `.session` references may remain (grep check in acceptance).

### A5. New file `App/Sources/Views/Profile/DatabaseRecoveryView.swift`

`struct DatabaseRecoveryView: View` — `let failure: DatabaseFailure`, `let onChange: (AppServices.State) -> Void`.

Layout (Theme tokens only, `ink` page, works in light and dark, scrolls at large text sizes):
- SF Symbol `externaldrive.badge.exclamationmark` (decorative, hidden from VoiceOver).
- Title (`.isHeader` trait): "Spotter can't open your workouts".
- Body: "Your data is still on this phone. Try again, or share the database files to keep a copy before starting fresh."
- `DisclosureGroup("Details")` with `failure.summary` and `failure.details` in a monospaced, `.textSelection(.enabled)` text.
- **Try again** (primary button style): `onChange(AppServices.retry())`. If still failed, show a toast-free inline line
  "Still can't open it." under the buttons (state var), and keep the details updated with the new failure.
- **Share database files**: on tap, `DatabaseFiles.archive(DatabaseFiles.items(for: Database.defaultStoreURL))` in a
  `Task` (zip work off the main actor via `Task.detached`), then present the system share sheet for the zip URL
  (`ShareLink` can't be built before the file exists, so use a `.sheet` with a `UIActivityViewController`
  representable, or `ShareLink` shown after the archive succeeds — either is fine). Error → inline text
  "Couldn't prepare the files: <localizedDescription>". Hidden when `items` is empty.
- **Start fresh…** (destructive style, secondary): confirmation `.alert` / `.confirmationDialog`:
  title "Start fresh?", message "Your current database is moved to a backup folder inside Spotter, not deleted. You'll
  start with no workouts. You can share the backup later from Settings › Data.", buttons "Start fresh" (destructive)
  and "Cancel". On confirm: `do { onChange(try AppServices.startFresh()) } catch { inline error text }`.
- This view must not use `@Environment(ExerciseCatalog.self)`, `WorkoutSession`, `@Query`, `\.modelContext` or
  `overlayHost` (none exist in this state). Use plain SwiftUI alerts, not the app's `overlay`.

### A6. Settings: recovered backups

In `DataTransferSection` (`App/Sources/Views/Profile/DataTransferViews.swift`), after its existing rows, when
`DatabaseFiles.recoveredBackups(storeURL: Database.defaultStoreURL)` is non-empty (computed in `.task`/`onAppear`, not
in `body`), show one row per backup: title "Recovered database", value = the folder's date formatted
`.dateTime.day().month().year().hour().minute()`, icon `externaldrive.badge.timemachine`. Tapping archives that
folder's contents (`DatabaseFiles.archive(contentsOfFolder)`) and presents the share sheet as in A5. Same row styling
as the neighbouring rows in that section.

---

## B. Versioned schema and stable IDs

### B0. Fixture first (before touching any `@Model`)

Generate a golden store with **today's unmodified models** (commit `a99a320`):

1. Add a temporary test (e.g. `App/Tests/FixtureGenerator.swift`) that creates
   `ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(url: <dir>/default.store))` and
   inserts, then saves:
   - Finished workout "Push Day": `startedAt` 2026-11-30 18:00 UTC, `endedAt` +62 min, notes "Felt strong",
     `healthID` = `UUID(uuidString: "11111111-1111-1111-1111-111111111111")`, `routineID` = `2222…2222`.
     Exercises: `bench-press` (order 0, rest 120, supersetGroup 1) with 3 sets
     (warmup 40×10 completed; normal 80×8 rpe 8 completed, `completedAt` set; failure 70×12 completed) and
     `custom-fixture` (order 1, supersetGroup 1) with 1 normal set 20×12 completed.
   - In-progress workout "Evening Workout" (no `endedAt`) with one exercise `back-squat` and one uncompleted set 100×5.
   - Routine "Pull Day", `uuid` `3333…3333`, folder "Main", order 2, `lastStartedAt` 2026-11-28; one exercise `deadlift`
     with 2 `RoutineSet`s (warmup 60×5, normal 140×5).
   - `CustomExercise` named "Fixture Curl", id forced to `"custom-fixture"` after init, `isArchived = true`,
     tracking `.weightedReps`, secondary `["forearms"]`.
   - `BodyMeasurement` weight 82.5 on 2026-11-29 `fromHealth: true`; waist 84 on the same day.
   - `ProgressPhoto` 2026-11-29, note "front", `imageData` = 64 bytes of `0xAB` (small, so it stays inline).
2. Run it once, copy every produced file (`default.store`, `-wal`, `-shm`, and `.default_SUPPORT` if it exists) into
   `App/Tests/Fixtures/V1Store/`. (Write to a temp dir in the simulator and copy from the host path it prints, or any
   equivalent; the files must come from the unmodified models.)
3. Delete the generator test. Add `App/Tests/Fixtures/README.md` describing exactly how the fixture was made and that
   it must never be regenerated with newer models.
4. `App/project.yml`, target `LiftTests`: exclude the fixture folder from the `Tests` source entry and add it as a
   folder resource:
   ```yaml
   sources:
     - path: Tests
       excludes: ["Fixtures/**"]
     - path: Tests/Fixtures
       type: folder
       buildPhase: resources
   ```
   Load it in tests with `Bundle(for: <a test class>.self).url(forResource: "Fixtures", withExtension: nil)`.
   Tests must **copy** the fixture into a fresh temp dir before opening it (migration rewrites files).

### B1. New file `App/Sources/Models/Schema.swift`

```swift
import Foundation
import SwiftData

/// The models as first shipped (before versioning). Frozen: never edit these copies.
enum SchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [Workout.self, WorkoutExercise.self, WorkoutSet.self, Routine.self, RoutineExercise.self, RoutineSet.self,
         CustomExercise.self, BodyMeasurement.self, ProgressPhoto.self]   // the nested copies below
    }
    @Model final class Workout { … }   // and the other eight
}

/// Current models (the top-level classes in Records.swift and Body.swift).
enum SchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    static var models: [any PersistentModel.Type] { AppSchema.models }
}

enum AppMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self] }
    static var stages: [MigrationStage] { [.lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self)] }
}
```

Rules for the `SchemaV1` copies:
- Copy the **stored** properties of all nine models exactly as they are at `a99a320`: same names, types, optionality,
  default values, `@Relationship(deleteRule:inverse:)` (inverses point at the nested V1 types),
  `@Attribute(.externalStorage)` on `ProgressPhoto.imageData`. Copy an `init` that sets every non-defaulted property.
  No computed properties, methods or extensions.
- A comment above the enum: copied from commit `a99a320`; do not edit; to change the models, add `SchemaV3` with new
  frozen copies of V2 and a stage.
- `AppSchema.models` stays the list of top-level (V2) classes; existing tests keep using it.

### B2. `Records.swift`: the V2 change

- `Workout`: add
  ```swift
  /// Stable identity (Health sync identifier, rows). Set in init; older rows are backfilled at launch.
  var uuid: UUID?
  ```
  and `self.uuid = UUID()` in `init`.
- `WorkoutSet`: the same `var uuid: UUID?`, `self.uuid = UUID()` in `init`, plus:
  ```swift
  /// Identity for list rows, keypad fields and the rest-timer row. Unlike `persistentModelID`, it doesn't change
  /// when a new set is first saved. Falls back to `persistentModelID` only for a row not yet backfilled.
  var rowID: AnyHashable { uuid.map { AnyHashable($0) } ?? AnyHashable(persistentModelID) }
  ```
- Update the comment at the top of `Records.swift`: models are versioned in `Schema.swift`; every change needs a new
  schema version.

### B3. `StableIDs.backfill`

In `Schema.swift` (or `Records.swift`):

```swift
@MainActor
enum StableIDs {
    /// Gives every Workout and WorkoutSet without a uuid a new one, then saves. Returns how many were assigned.
    /// Idempotent. On a save failure it logs and leaves the in-memory values (autosave retries).
    @discardableResult static func backfill(_ context: ModelContext) -> Int
}
```

Fetch with `#Predicate { $0.uuid == nil }` for each type. Save only when something was assigned.

### B4. Use the stable IDs

- `WorkoutEditor.SetSnapshot`: capture `uuid` from the set; `make(order:)` sets `set.uuid = uuid ?? UUID()`. So undo
  restores the same identity and `WorkoutEditSession.save` keeps set identities across an edit.
- `WorkoutEditSession.save`: when rebuilding, nothing else changes (the `Workout` object itself is kept, so its uuid
  stays).
- `WorkoutLog.swift` `ExerciseLogSection`: `ForEach(Array(sets.enumerated()), id: \.element.rowID)`;
  `previousKey: prev.map { "\($0.rowID)" } ?? "none"`; the rest row match
  `session.restAfterSet == set.rowID`.
- `WorkoutSession.restAfterSet`: type `AnyHashable?`, set to `set.rowID`.
- `Keypad.swift` `KeypadSlot.meta`: `id: "\(set.rowID)-\(column)"`, `scrollID: set.rowID`.
- `WorkoutLog.swift` scroll handler: rows are now `AnyHashable`; scroll with `proxy.scrollTo(id, …)` where `id` is the
  `AnyHashable` itself (update the comment). Verify by reasoning that `ForEach`'s id type and the value passed to
  `scrollTo` are both `AnyHashable`.
- Any other `persistentModelID` use for **sets** in views moves to `rowID`. Workout/photo/exercise uses of
  `persistentModelID` stay as they are.

---

## C. Apple Health

`App/Sources/Models/HealthSync.swift`:

1. **Pure helpers (testable):**
   ```swift
   nonisolated static func syncIdentifier(for workoutUUID: UUID) -> String   // "spotter-workout-<uuid lowercased>"
   nonisolated static func syncVersion(at date: Date) -> Int                // Int(date.timeIntervalSince1970 * 1000)
   nonisolated static func workoutMetadata(name: String, uuid: UUID?, version: Int) -> [String: Any]
   // always HKMetadataKeyWorkoutBrandName: name; plus, when uuid != nil,
   // HKMetadataKeySyncIdentifier: syncIdentifier(for:), HKMetadataKeySyncVersion: NSNumber(value: version)
   ```
2. **In-flight guard:** a small reusable type in the same file:
   ```swift
   @MainActor
   struct InFlight<Key: Hashable> {
       private var keys: Set<Key> = []
       mutating func begin(_ key: Key) -> Bool   // false if already in flight
       mutating func end(_ key: Key)
   }
   ```
   `HealthSync` holds `private var saving = InFlight<PersistentIdentifier>()`.
3. **`save(_ workout:)`:**
   - Guard as today, then `guard saving.begin(workout.persistentModelID) else { return }`, `defer { saving.end(…) }`.
   - After the guard, re-check `workout.healthID == nil` (another path may have finished while we waited).
   - Metadata from `workoutMetadata(name:uuid:version: syncVersion(at: .now))`.
   - After `finishWorkout()` returns a workout: set `workout.healthID = saved.uuid`, then **save immediately**:
     `if let context = workout.modelContext, context.autosaveEnabled { context.saveOrLog() }`.
4. **`resave(_:)`:** unchanged order (delete old by `healthID`, clear it, save). The new save carries a higher sync
   version, so even if the delete failed, Health replaces the old copy instead of keeping two.
5. **`delete(healthID:syncIdentifier:)`:** replace `delete(healthID:)`. Deletes samples matching the Health UUID **or**
   `HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [syncIdentifier])` for
   workouts (either may be nil; do nothing when both are). `HistoryView.confirmDelete` captures both before deleting
   (`workout.uuid.map(HealthSync.syncIdentifier(for:))`).
6. `backfill` keeps its shape; the in-flight guard now makes `finish` + `backfill` running together safe.
7. `WorkoutSession.finish`: the trailing `context.saveOrLog()` after `HealthSync.shared.save` stays (harmless).

---

## D. Live Activity

### D1. `App/Shared/WorkoutActivityAttributes.swift`

Add to `ContentState`:

```swift
/// Showing a rest countdown at `now`. A stale activity (its stale date passed while the app was suspended) never is.
func isResting(now: Date, isStale: Bool) -> Bool { !isStale && restEnd.map { $0 > now } ?? false }
```

### D2. `App/Sources/Models/WorkoutActivity.swift`

```swift
@MainActor
final class WorkoutActivity {
    private var activity: Activity<WorkoutActivityAttributes>?
    private var tail: Task<Void, Never>?

    /// Runs `operation` after every previously enqueued one finishes.
    private func enqueue(_ operation: @escaping @Sendable () async -> Void)

    /// Pure: the content to send. Stale at the end of a rest, so the Lock Screen drops the countdown even if the app
    /// is suspended when the rest ends.
    nonisolated static func content(_ state: WorkoutActivityAttributes.ContentState) -> ActivityContent<WorkoutActivityAttributes.ContentState>
    // staleDate = state.restEnd (nil when not resting)
}
```

- `enqueue`: `let previous = tail; tail = Task.detached { await previous?.value; await operation() }`.
- `start(workout:state:)`: on the main actor, **first** capture `let stale = Activity<…>.activities.map(\.id)`; then
  `enqueue` ending exactly those ids (`.immediate`); then (if enabled) `Activity.request(…, content: Self.content(state))`
  synchronously. The new activity's id is never in `stale`.
- `resume`: keep the first running activity; enqueue ending any others by id; then `update`.
- `update`: capture id and content, `enqueue` the lookup-by-id + `update(content)`.
- `end()`: capture all current ids, set `activity = nil`, `enqueue` ending them.
- Keep the `Activity isn't Sendable` lookup-by-id pattern inside the enqueued closures.

### D3. Widget extension `App/Widgets/LiftWidgets.swift`

- Delete the file-private `isResting(_:)`. Use `state.isResting(now: .now, isStale: context.isStale)` in the Dynamic
  Island closures, and pass `isStale` into `LockScreenView` and `RestOrExercise` (new `let isStale: Bool`).

### D4. Rest-over alert when overdue

`WorkoutSession`:

```swift
/// The rest task can wake long after the rest ended (app suspended). Only alert when it's on time.
nonisolated static func shouldAlertRestOver(end: Date, now: Date) -> Bool { now.timeIntervalSince(end) < 2 }
```

In `scheduleRestEnd`'s task: call `Haptics.restOver()` and the announcement only when `shouldAlertRestOver(end:now:)`;
always clear `restEnd` and update the activity.

---

## E. Widget week after a time-zone change

`App/Shared/WidgetSnapshot.swift`:

- New stored property `var weekKey: String?` (optional so old snapshot files still decode), documented as
  "The week this snapshot's `week` and totals belong to, as wall-clock components in the writer's calendar".
- `nonisolated static func weekKey(for date: Date, calendar: Calendar) -> String` →
  `"\(yearForWeekOfYear)-W\(weekOfYear)"` from `calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from:)`.
- `WidgetSync.update` and `WidgetSnapshot.empty` set `weekKey` for `now`. Update the memberwise initialiser call
  sites (including `placeholder` and tests) as needed; prefer a default of `nil` in a custom init only if the
  memberwise init becomes awkward.
- `rolledOver(to:calendar:)` new logic:
  1. `let key = Self.weekKey(for: now, calendar: calendar)`.
  2. If `weekKey == key`: **same wall-clock week**. Keep totals and streak. Rebuild `week` as the seven days of the
     reader's current week (`calendar.dateInterval(of: .weekOfYear, for: now).start + i days`), keeping
     `trained` **by index** from the stored `week` (index i ↔ i). Set nothing else. Return.
  3. If `weekKey != nil` and differs: new week — reset exactly as today (fresh days, zero totals, streak rule
     unchanged), and set `weekKey = key`.
  4. If `weekKey == nil` (snapshot written by an older build): today's logic unchanged.
- `ProgressWidgets.swift` `WeekDots`: weekday label opacity for non-today days `0.45` → `0.6` (≥ 4.5:1 on the widget
  background).

---

## F. UI audit items

### F1. H9: 3D demos, Reduce Motion and pause

**StickKit** (`StickKit/Sources/StickKit/StickView.swift`):
- `StickMTKView`: `public func seek(to seconds: Double)` sets `playhead = Self.wrapped(seconds, duration:)` and redraws
  (`updateRendering()` / `setNeedsDisplay()` as appropriate in the current render-policy code).
- `nonisolated static func wrapped(_ seconds: Double, duration: Float) -> Double` (internal, testable): `0` when
  duration ≤ 0, else the non-negative remainder.
- `StickView` animation initialiser gains `startTime: Double = 0` (last parameter); `make()` calls
  `view.seek(to: startTime)` once. `update` never re-seeks.
- Test in `StickKit/Tests/StickKitTests/RenderPolicyTests.swift` (or a new file): `wrapped` for 0, inside, exactly
  `duration`, above, negative, zero duration.

**App** (`App/Sources/Views/Components/ExerciseVisuals.swift`):
- New pure helper:
  ```swift
  enum DemoPlayback {
      /// The user's choice if they made one, otherwise play unless Reduce Motion is on.
      static func isPlaying(choice: Bool?, reduceMotion: Bool) -> Bool { choice ?? !reduceMotion }
  }
  ```
- `ExerciseAnimationView` new parameters (all defaulted, existing call sites compile):
  `var interactive = true` (drag to rotate), `var showsPlaybackControl = true`,
  `var controlAlignment: Alignment = .bottomTrailing`, `var extendsUnderSafeArea = false`.
  State `@State private var choice: Bool?`.
- Body: `StickView(…, idleSpin: playing && spin && !reduceMotion ? Self.spin : 0, playbackSpeed: playing ? speed : 0,
  …, startTime: Double(info.thumbnail))` with `.allowsHitTesting(interactive)` and, when `extendsUnderSafeArea`,
  `.ignoresSafeArea()` applied to the `StickView` only. The playback button is an `.overlay(alignment:
  controlAlignment)` on the figure, inside the safe area, padded 10 pt.
- Button: `Image(systemName: playing ? "pause.fill" : "play.fill")`, 13 pt bold, `.buttonStyle(.glass)`, visual about
  34 pt, hit target ≥ 44 pt (`minimumHitTarget()`), `accessibilityLabel(playing ? "Pause demo" : "Play demo")`.
  Tapping sets `choice = !playing` (with `Haptics.select()`). No animation on the swap under Reduce Motion.
- Paused uses speed 0 and spin 0, so batch 3's render policy draws once and stops. Dragging still rotates.

Call sites:
- `Stage` (`ExerciseVisuals.swift`): `ExerciseAnimationView(info:, outline: 1.5, interactive: interactive,
  controlAlignment: .topTrailing)` (the content panel covers the bottom edge); remove the outer
  `.allowsHitTesting(interactive)`.
- `HeroStage` (`WorkoutHomeView.swift`): `ExerciseAnimationView(info:, outline: 1.5, spin: false, active: active,
  interactive: false)`; remove the outer `.allowsHitTesting(false)`. Keep the figure hidden from VoiceOver by applying
  `.accessibilityHidden(true)` to the `StickView` inside (add a parameter `figureAccessibilityHidden: Bool = false` to
  `ExerciseAnimationView` for this) so the play/pause button stays accessible.
- `ExerciseDetailView` inline card: `controlAlignment: .bottomLeading` (expand is top-trailing, speed control
  bottom-trailing).
- `ExerciseDetailView` full screen: `ExerciseAnimationView(info:, outline: 2, speed: speed, controlAlignment:
  .bottomLeading, extendsUnderSafeArea: true)`; remove the outer `.ignoresSafeArea()`.
- `WorkoutLog.swift` demo row: default alignment.

### F2. H10: photo viewer

`MeasurementsView.swift` `PhotoViewer` and `PhotoCompareView`: add `.environment(\.colorScheme, .dark)` to the
`NavigationStack`. If the navigation title is still dark-on-black in light mode in the simulator, also add
`.toolbarColorScheme(.dark, for: .navigationBar)`. Captions keep `.secondary` (correct once dark).

### F3. M1: follow the system appearance by default

- `AppearanceMode`: `static let defaultValue: AppearanceMode = .system`. Both `@AppStorage(AppearanceMode.key)`
  declarations (`LiftApp.swift`, `ProfileView.swift` SettingsView) default to `AppearanceMode.defaultValue`.
- `App/project.yml`: delete `INFOPLIST_KEY_UIUserInterfaceStyle: Dark` (it would pin "Auto" to dark).
- Users who already picked Light or Dark keep it (the key is stored).
- Update the header comment in `DesignSystem.swift` ("Studio (light, the default)") and `App/DESIGN.md` line 66–67
  ("Light (the default)") to say the default follows the system.

### F4. M13: Reduce Motion gaps

Add to `Motion`:

```swift
/// `transition`, or a plain fade when Reduce Motion is on.
static func transition(_ transition: AnyTransition, reduceMotion: Bool) -> AnyTransition { reduceMotion ? .opacity : transition }
```

Fix each site (add `@Environment(\.accessibilityReduceMotion) private var reduceMotion` where missing):

| Site | Change |
|---|---|
| `Overlays.swift` `ActionMenu` page transition (~395) | `reduceMotion ? .opacity : .asymmetric(…)` (current slide) |
| `WorkoutLog.swift` record badge transition (~677) | `Motion.transition(.scale(scale: 0.6).combined(with: .opacity), reduceMotion:)` |
| `WorkoutLog.swift` record badge animation (~687) | `reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.35, dampingFraction: 0.6)` |
| `WorkoutLog.swift` demo row transition (~230) | `Motion.transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)), reduceMotion:)` |
| `MusclesWorked.swift` role text (~40, ~48) | transition via `Motion.transition`; `.animation(Motion.response(reduceMotion), value: focused)` |
| `CalendarView.swift` `shift(_:)` (~183) | `withAnimation(Motion.response(reduceMotion))` |
| `Controls.swift` `DateSheet.monthButton` (~297) | `withAnimation(Motion.response(reduceMotion))` |
| `Controls.swift` search clear button transition (~103) | `Motion.transition(.scale.combined(with: .opacity), reduceMotion:)` |
| `ProfileView.swift` flame (~51) | `.symbolEffect(.bounce, value: reduceMotion ? 0 : weeks)` |
| `RootView.swift` `ActiveWorkoutBar` rest timer (~124, ~130) | transition via `Motion.transition`; `.animation(Motion.response(reduceMotion), …)` |
| `WorkoutHomeView.swift` routine card transition (~230) | `Motion.transition(.opacity.combined(with: .scale(scale: 0.97)), reduceMotion:)` |

### F5. Contrast

- `Theme`: introduce hex pairs so tests can check contrast without resolving `Color`:
  ```swift
  struct HexPair: Sendable { let light: UInt32; let dark: UInt32 }
  enum Palette {   // nonisolated
      static let ink, iron, steel, chalk, ash, signal, signalText, positiveText, hero, raised, stagePanel: HexPair
  }
  ```
  and build those `Theme` colours from them (`adaptive(Palette.ash)` overload). Values unchanged **except**:
  - `signalText.light` `0xC43A0C` → `0xB2330A` (was 4.26:1 on steel; now 5.0)
  - `positiveText.light` `0x1B7A45` → `0x166C3D` (was 4.31:1 on steel; now 5.19)
  Update the two doc comments with the new ratios.
- Replace text colours that fail:
  - `Calculators.swift:122` `.foregroundStyle(.orange)` → `Theme.signalText`.
  - `Calculators.swift:236` warm-up "W" `Theme.gold` → `Theme.signalText`.
  - `DataTransferViews.swift:203` `Color.orange` → `Theme.signalText`.
- Widget weekday labels: §E.

### F6. Hit targets (visuals unchanged, tappable area ≥ 44 pt)

| Site | Change |
|---|---|
| `WorkoutLog.swift` `InlineRestBar` | Visible capsule stays 32 pt; tappable area ≥ 44 pt tall (e.g. `.padding(.vertical, 6)` + `.contentShape(Rectangle())` on the button label, or the toast pattern). Row layout may grow by ≤ 12 pt. |
| `WorkoutLog.swift` `KeypadNumberField` (~968) | `.minimumHitTarget(width: false)` on the label after its background/overlay. |
| `Overlays.swift` `ActionMenu` back button (~363) | `.minimumHitTarget()` after the circle background. |
| `WorkoutHomeView.swift` routine editor exercise ellipsis (~561) | `.minimumHitTarget()`. |
| `WorkoutHomeView.swift` routine editor set-kind badge (~600) | `.minimumHitTarget(width: false)` inside the label. |
| `ExerciseDetailView.swift` expand button | label `.frame(minWidth: 44, minHeight: 44)`. |
| `Controls.swift` `SegmentedTabs` compact | each segment's tappable height ≥ 44 pt with the pill's look unchanged (e.g. a 44 pt `contentShape(Rectangle())` frame with compensating negative padding). |

### F7. Deleted models read during dismissal

- `HistoryView.swift` workout detail view: at the top of `body`, if `workout.isDeleted || workout.modelContext == nil`,
  render `Theme.ink` only (no reads of the workout).
- `MeasurementsView.swift` `PhotoViewer`: iterate `photos.filter { !$0.isDeleted && $0.modelContext != nil }`, and
  guard the `navigationTitle` read of `selection` the same way (empty title when deleted).

### F8. `App/AUDIT.md`

Update the status block: H9, H10, M1, M13 fixed (4 Dec 2026, batch 4); note the contrast and hit-target follow-ups.

---

## Implementation order

1. **B0 fixture** with unmodified models. Build and run tests once to confirm the generator ran; copy files; delete the
   generator; wire `project.yml`; `xcodegen`.
2. B1–B3 (schema, uuid, backfill), A1–A6 (database open, recovery, intents, settings row). Build.
3. B4 (stable IDs in views/keypad/session).
4. C (Health), D (Live Activity + rest alert), E (widget).
5. F1 (StickKit first, `swift test`), F2–F8.
6. Write `App/Tests/Batch4Tests.swift`, run everything.

## Tests — `App/Tests/Batch4Tests.swift` (Swift Testing, same style as `Batch3Tests.swift`)

1. **Fixture migration:** copy `Fixtures/V1Store` to a temp dir; `Database.open(url:)` succeeds; counts (2 workouts,
   4+1 sets … exact numbers from B0), every field listed in B0 round-trips (names, dates, notes, healthID, routineID,
   supersetGroup, kinds, weights, reps, rpe, completedAt, routine uuid/folder/order/lastStartedAt, custom exercise
   fields incl. `isArchived` and `secondary`, measurements incl. `fromHealth`, photo note and bytes).
2. **Backfill:** on the migrated store all `Workout.uuid` / `WorkoutSet.uuid` are nil before and non-nil and unique
   after `StableIDs.backfill`; it returns the count; a second call returns 0 and leaves `hasChanges == false`.
   Reopening the store keeps the same uuids.
3. **Plan used:** record (e.g. via a test-only hook or by opening with the plan alone) that the fixture opens with
   `AppMigrationPlan` on attempt 1 — i.e. `try ModelContainer(for: Database.schema, migrationPlan: AppMigrationPlan.self,
   configurations: …)` doesn't throw on a fresh copy.
4. **Failure:** a temp dir whose `default.store` is 4 KB of random bytes → `Database.open` returns `.failure` with
   non-empty details. A non-existent store path → success (empty store).
5. `Database.defaultStoreURL == ModelConfiguration().url`.
6. **DatabaseFiles:** in a temp dir with fake `x.store`, `x.store-wal`, `x.store-shm`, `.x_SUPPORT/a`: `items` lists 4;
   `moveAside` (fixed date and UTC) moves all into `Recovered/2026-12-04-093000/` and leaves none at the store path;
   `recoveredBackups` returns that folder; `archive` returns an existing non-empty `.zip`; `archive([])` throws;
   `moveAside` with nothing to move throws.
7. **Stable IDs:** a new `WorkoutSet` inserted into an in-memory context keeps the same `rowID` across the first
   save (and `persistentModelID` differs before/after — documents the bug); `addSet`, `start(routine)`,
   `repeatWorkout` and CSV import produce sets with uuids; `SetSnapshot` round trip keeps the uuid;
   `WorkoutEditSession.save` keeps each surviving set's uuid.
8. **Health helpers:** `syncIdentifier`, `syncVersion` (strictly increasing for increasing dates),
   `workoutMetadata` with and without uuid; `InFlight` begin/begin/end/begin.
9. **Live Activity:** `WorkoutActivity.content` stale date = `restEnd` / nil; `ContentState.isResting` true/false for
   future end, past end, stale.
10. **Rest alert:** `shouldAlertRestOver` at 0 s, 1.9 s, 2 s, 60 s overdue.
11. **Widget:** written in Toronto Wednesday with trained Mon/Wed, read in Vancouver Thursday → totals and streak kept,
    `week` dates are Vancouver midnights of the same Mon–Sun, trained flags at the same indices, `isDateInToday`
    works; read Sunday 22:00 Vancouver (Monday in Toronto) → still kept; read next Monday Vancouver → reset;
    snapshot with `weekKey == nil` behaves exactly as before (existing batch 2 tests still pass unchanged); `weekKey`
    survives an encode/decode round trip and a pre-batch-4 JSON (no `weekKey`) still decodes.
12. **Contrast:** for each of `ash`, `signalText`, `positiveText`, `chalk` on each of `ink`, `iron`, `steel`, `raised`,
    `stagePanel`, light and dark, WCAG ratio ≥ 4.5 (helper computing relative luminance in the test file).
13. `AppearanceMode.defaultValue == .system`.
14. `DemoPlayback.isPlaying` truth table.
15. StickKit: `wrapped` cases (in the StickKit test target).

Existing suites (113 app tests, 22 StickKit tests) must still pass.

## Acceptance criteria

1. `grep -rn "fatalError" App/Sources` → none.
2. `grep -rn "AppServices\.\(container\|catalog\|session\)" App/Sources` → none.
3. `App/Sources/Models/Schema.swift` has `SchemaV1` with nine nested `@Model` copies, `SchemaV2`, `AppMigrationPlan`
   with one lightweight stage; `App/Tests/Fixtures/V1Store/default.store` exists and the generator test is gone.
4. `grep -n "persistentModelID" App/Sources/Views/Workout/WorkoutLog.swift App/Sources/Design/Keypad.swift
   App/Sources/Models/WorkoutSession.swift` → none.
5. `grep -n "INFOPLIST_KEY_UIUserInterfaceStyle" App/project.yml` → none; both appearance `@AppStorage`s use
   `AppearanceMode.defaultValue`.
6. Every site in the F4 table references `reduceMotion`.
7. `grep -rn "\.orange" App/Sources` → only `DataTransferViews.swift` swipe tint (non-goal).
8. `grep -n "func isResting" App/Widgets/LiftWidgets.swift` → none.
9. `HealthSync` has no `delete(healthID:)` with one parameter left; `HistoryView` passes the sync identifier.
10. All tests in the list above exist and pass; no new compiler warnings in touched files.
11. Running with `-simulateDatabaseFailure` (DEBUG) shows the recovery screen; Try again then opens the app normally,
    without moving any files.

## Commands

```
cd StickKit && swift build && swift test
cd App && xcodegen && xcodebuild test -project Lift.xcodeproj -scheme Lift -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max'
```

Run `xcodegen` after adding files. Check warnings with
`xcodebuild … 2>&1 | grep -E "warning:" | grep -v "appintents\|CFBundleVersion\|version"` (pre-existing App Intents
and version-mismatch notices are known).

## Do not touch

- `StickKit` beyond `seek`/`wrapped`/`startTime` (render policy, renderer, shaders unchanged).
- `CSVTransfer.swift`, `Stats.swift`, `Progression.swift`, catalog data, `Exercises/`.
- The `SchemaV1` copies after the fixture exists (they must match the fixture).
- Git state: no commits, stashes, resets or branch changes.

## Report back

Files changed/created, the fixture generation steps you actually ran, every command with its result (test counts),
deviations from this spec and why, and anything you couldn't verify (for example the Health sync identifier
behaviour and the Live Activity, which need a device).

---

## Amendment (7 Dec 2026): Start fresh never moves or deletes files

After four review rounds, every round found a new way an interrupted move/verify/delete of the old store could strand
or lose data. The user chose a redesign. **This amendment replaces A2's `moveAside`/`recoveredBackups`, the
`.partial` staging, the `.cleanup-pending` marker, `finishPendingCleanups`, `verifyIdentical`, the removal/copy hooks
and every test of them.** Delete that code; don't keep it unused.

### Design

The old database is never touched. Start fresh switches the app to a **new store file** next to it, and the switch
is a single saved setting.

New `nonisolated enum DatabaseLocation` (in `Database.swift` or its own file):

```swift
nonisolated enum DatabaseLocation {
    static let activeKey = "activeStoreFileName"

    /// SwiftData's default store (in the app group container): ModelConfiguration().url.
    static var defaultStoreURL: URL

    /// The store the app opens: the file named under `activeKey` in the same folder as `defaultStoreURL`,
    /// or `defaultStoreURL` when nothing is saved (every install until the first Start fresh).
    /// A saved name that isn't a plain "fresh-….store" file name (path separators, "..") is ignored.
    static func activeStoreURL(defaults: UserDefaults = .standard) -> URL

    /// Points the app at a new, not-yet-existing store "fresh-<yyyyMMdd-HHmmss>.store" (POSIX, UTC; add "-2", "-3"…
    /// if a file with that name exists) and returns its URL. Writes only the setting; no file is created, moved or deleted.
    static func startFresh(now: Date = .now, defaults: UserDefaults = .standard) -> URL

    /// Earlier stores in that folder that still exist and aren't active: `default.store` and any "fresh-*.store",
    /// newest first (by the file's creation date), with their dates for display.
    static func earlierStores(defaults: UserDefaults = .standard) -> [(url: URL, date: Date)]
}
```

- `Database.open(url:)` keeps its signature; `AppServices.load()` calls `Database.open(url: DatabaseLocation.activeStoreURL())`.
  Remove every cleanup step from `Database.open` (it only creates the parent folder, then the two container attempts).
- `AppServices.startFresh()` becomes synchronous again (no file work): in DEBUG while simulating it only clears the
  simulation; otherwise `DatabaseLocation.startFresh()`, then `state = load()`. If the fresh store also fails to open,
  the recovery screen shows that failure (Share then shares the fresh store's files).
- `DatabaseFiles` keeps only `items(for:)` and `archive(_:now:timeZone:)` (each zip in its own
  `temporaryDirectory/<UUID>/` folder, one export at a time in the UI).

### UI

- **Recovery screen:** Share database files archives `DatabaseFiles.items(for: DatabaseLocation.activeStoreURL())`
  (the complete, untouched files). Start fresh confirmation text: title "Start fresh?", message "Your current database
  stays on this phone, untouched. Spotter starts a new, empty one. You can share the old one later from Settings ›
  Data.", buttons "Start fresh" (destructive) and "Cancel". No progress state is needed (nothing slow happens), but
  keep actions disabled while a share archive is being prepared.
- **Settings › Data:** replace the "Recovered database" rows with one row per `DatabaseLocation.earlierStores()`:
  title "Earlier database", value = its date, same icon and share behaviour (archive `items(for:)` of that store).
  Computed in `.task`/`onAppear`, not in `body`. No delete option (non-goal).

### Also (round-4 nit)

- `OperationChains`' per-key depth accounting and `depth(_:)` accessor compile only under `#if DEBUG` (the ordering
  test runs in Debug). No test hooks remain in `DatabaseFiles`.

### Tests (replace the removed DatabaseFiles move/cleanup tests)

Use `UserDefaults(suiteName: "batch4-\(UUID())")` and temp folders; pass the folder explicitly where needed (add an
internal `directory:` parameter defaulting to `defaultStoreURL`'s folder if that makes tests possible).

1. No saved name → `activeStoreURL == defaultStoreURL`.
2. `startFresh` returns a "fresh-….store" URL in the same folder, saves it, `activeStoreURL` returns it; no file was
   created, moved or deleted (directory listing and the old store's bytes unchanged).
3. Same second twice with an existing file → "-2" suffix.
4. Invalid saved names ("../x.store", "a/b.store", "", "default.store-wal") are ignored → default URL.
5. `earlierStores` lists `default.store` (and an older fresh store) but not the active one, newest first.
6. End to end: a garbage `default.store` → `Database.open` fails; `startFresh` → opening the new URL succeeds; the
   garbage file is byte-identical afterwards and listed by `earlierStores`.
7. `archive` (existing tests, including the concurrent one) still pass.

### Acceptance (added)

- `grep -n "moveAside\|cleanup-pending\|finishPendingCleanups\|verifyIdentical\|removalHook\|\.partial\|Recovered" -r App/Sources App/Tests`
  → none.
- `grep -rn "removeItem" App/Sources/Models/Database*.swift` → only temp-directory zip housekeeping, never a store file.
