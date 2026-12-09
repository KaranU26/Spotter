# Batch 2: correctness fixes

- **Date:** 2 Dec 2026
- **Status:** ready to implement
- **App:** Spotter (code name Lift), `App/`. SwiftUI + SwiftData, iOS 26.1, Swift 6, default actor isolation MainActor.

## Baseline (read first)

The working tree holds uncommitted work that is **not** part of this batch:
- the product owner's design work
- all of batch 1, including the untracked files `App/Sources/Models/WorkoutEditSession.swift`, `App/Tests/Batch1Tests.swift` and
  `docs/`

That whole state is pinned, untracked files included, as the ref `refs/spotter/batch2-base`.

Plain `git diff refs/spotter/batch2-base` reports batch 1's untracked files as deleted. To see **only this batch**, build a
throwaway index:

```bash
I=$(mktemp); cp .git/index "$I"; GIT_INDEX_FILE="$I" git add -A
GIT_INDEX_FILE="$I" git diff --cached refs/spotter/batch2-base -- . ':(exclude)docs'
GIT_INDEX_FILE="$I" git diff --cached --stat refs/spotter/batch2-base -- . ':(exclude)docs'
rm "$I"
```

This uses only a temporary index file, so it doesn't change the repo's index, HEAD or branches. Don't commit, stash, reset or
check out.

## Goal

Fix numbers and states that are wrong without crashing:

1. **Supersets:**
   - Joining an exercise to a superset that isn't next to it dissolves the superset.
   - Undoing an exercise removal breaks its superset.
2. **Custom exercises:** deleting one rewrites history ("0 kg × 0", zero volume), and so does changing "Logged as".
3. **Streaks:**
   - The current streak stops at 104 weeks, and the longest streak ignores anything older than 10 years.
   - The widget keeps an old streak after a missed week.
   - The widget shows made-up sample numbers before the app has written anything.
4. **Body weight:** deleting every weigh-in leaves the old value in use, and a launch can recreate it.
5. **Monthly recap:** compares a part month with a whole month.
6. **Routines:** discarding a workout restored after relaunch still marks its routine as done.
7. **CSV:**
   - Day/month order in slash dates is guessed for each row, so 03/04 is always read as US-style.
   - Exported text fields can run as spreadsheet formulas.
8. **Assisted-exercise chart:** "Heaviest weight" plots the assistance.

## Product decisions (made by the product owner, 2 Dec 2026)

- **Deleting a custom exercise that is used** in any workout or routine **archives** it. It disappears from the library and the
  picker, history keeps it, and it can be restored from **Settings › Archived exercises**. An unused custom exercise is still
  deleted for real.
- **"Logged as" is locked** once a custom exercise is used in any workout or routine.
- **The recap for the current month** compares against **the same days of last month**. Finished months compare whole months.
- **Assisted exercises:** the chart's "Heaviest weight" is replaced by **"Least assistance"**.

## Non-goals

- Performance (batch 3). The new streak code just mustn't be slower than today's.
- Versioned schema, Health and Live Activity hardening, and stable set ids (batch 4).
- The widget "LAST … ago" text refresh, widget colours, and the audit's accessibility and contrast items.
- The App Group id (`group.com.example.lift`). The product owner sets that.
- CSV import matching against archived customs. Imported unknown names still create new custom exercises.

## Schema changes (the only ones allowed)

Each new property is optional or has a default, so SwiftData migrates existing stores automatically, which the comment at the
top of `Records.swift` requires.

| Model | New property | Purpose |
|---|---|---|
| `CustomExercise` | `var isArchived: Bool = false` | Archive instead of delete |
| `Workout` | `var routineID: UUID?` | Which routine a workout was started from, so the routine is stamped only when the workout is finished |

Add no other stored properties, and don't rename or remove any.

---

## 1. Supersets (`App/Sources/Models/WorkoutEditor.swift`)

### 1a. Joining an existing superset moves the joiner, not the target

The current `superset(a, with: b)` always moves `b` next to the group. When `a` has no group and `b` does, `a` should join `b`'s
group, so `a` is the one that moves.

```swift
func superset(_ a: WorkoutExercise, with b: WorkoutExercise) {
    guard a != b else { return }
    let group = a.supersetGroup ?? b.supersetGroup ?? ((workout.exercises.compactMap(\.supersetGroup).max() ?? 0) + 1)
    // The one joining: `a` when only `b` is already in a superset, otherwise `b`.
    let mover = (a.supersetGroup == nil && b.supersetGroup != nil) ? a : b
    let anchor = mover == a ? b : a
    a.supersetGroup = group
    b.supersetGroup = group
    var list = workout.orderedExercises.filter { $0 != mover }
    let lastMember = list.lastIndex { $0.supersetGroup == group } ?? list.firstIndex(of: anchor) ?? list.count - 1
    list.insert(mover, at: lastMember + 1)
    reorder(list)
}
```

When both are already in different groups, behaviour stays as today: `b` moves into `a`'s group, and `b`'s old group is
normalised away if it's left with one member.

### 1b. Undo of an exercise removal restores the partner's group

Removing one exercise from a two-exercise superset makes `normalizeSupersets` clear the partner's group as well. Undo must put it
back.

- Add a property to `ExerciseSnapshot`: `let partnerGroups: [(entry: WorkoutExercise, group: Int?)]`. These are the *other*
  entries whose `supersetGroup` changed during the removal, each with its value before the removal.
- **In `removeForUndo(_ entry:)`:**
  1. Record `let before = workout.exercises.filter { $0 != entry }.map { ($0, $0.supersetGroup) }`.
  2. Call `remove(entry)`.
  3. Store the pairs whose group now differs from the value recorded before.
- **In `restore(_ snapshot: ExerciseSnapshot)`:** before `reorder(list)`, set each partner entry's group back to its recorded
  value, but only if the partner still belongs to `workout` (`workout.exercises.contains(partner)`).

`ExerciseSnapshot` already lives on the main actor (`WorkoutEditor` is `@MainActor`), so it may hold model references. Mark the
tuple array's element type with a small struct if that reads better:
`struct PartnerGroup { let entry: WorkoutExercise; let group: Int? }`.

---

## 2. Custom exercises: archive and lock

### 2a. Model and catalog

- **`Records.swift`, `CustomExercise`:** add `var isArchived: Bool = false`.
- **`Catalog.swift`, `ExerciseInfo`:** add `var isArchived = false`, after `isCustom`. Keep it out of `CodingKeys`.
  `init(custom:animation:)` sets `isArchived = custom.isArchived`.
- **`Catalog.swift`, `ExerciseCatalog`:**
  - `exercises` (library, picker, CSV matcher, Settings count) contains **built-in plus non-archived custom** exercises only.
  - Add `private(set) var archived: [ExerciseInfo] = []`, the archived customs sorted by name.
  - `byID` includes **everything**, archived included, so history, routines, the logger, `name(_:)` and `catalog[id]?.tracking`
    still resolve them.
  - `rebuild(custom:)` splits on `isArchived`.

### 2b. Usage count

Add to `Stats` (`Stats.swift`):

```swift
/// How many distinct workouts (finished or in progress) and routines use an exercise.
static func usage(of exerciseID: String, in context: ModelContext) -> (workouts: Int, routines: Int)
```

- **Workouts:** fetch `WorkoutExercise` with `#Predicate { $0.exerciseID == exerciseID }` and count the distinct
  `workout?.persistentModelID` values that aren't nil.
- **Routines:** fetch `RoutineExercise` the same way and count the distinct `routine?.persistentModelID` values.

### 2c. Delete becomes archive when used (`ExerciseDetailView.swift`)

In the custom-exercise toolbar menu, work out `let usage = Stats.usage(of: info.id, in: context)` when the menu opens.

- **Exercise is archived:** the menu offers **Edit exercise** and **Restore exercise** (icon `arrow.uturn.backward`). Restore sets
  `isArchived = false`, saves, calls `catalog.reloadCustom(from:)` and shows the toast `"Restored \(info.name)"`.
- **Not archived, used** (`usage.workouts + usage.routines > 0`):
  - **Menu item:** "Archive exercise", icon `archivebox`, with the subtitle "Used in N workouts" or "Used in N routines", or
    both, as "Used in N workouts and M routines". Use singular forms for 1.
  - **Confirm sheet:** title `"Archive \(info.name)?"`, message
    `"It's hidden from your library and the exercise picker. Workouts and routines that use it keep it. You can restore it in Settings › Archived exercises."`,
    confirm button `"Archive exercise"`, not destructive.
  - **On confirm:** set `isArchived = true`, save, reload the catalog and dismiss.
- **Not archived, unused:** keep today's real delete. Change the confirm message to
  `"It isn't used in any workout or routine."`.
- **Header label:** when `info.isArchived`, show an "Archived" label under the exercise name in the header, styled like the
  existing secondary text (`Theme.ash`), so it's clear when you open it from history.
- **Start button:** hide the bottom Start / Add to workout button when `info.isArchived`.

### 2d. Archived exercises screen

- **New file** `App/Sources/Views/Exercises/ArchivedExercisesView.swift`, containing `struct ArchivedExercisesView: View`:
  - A list of `catalog.archived`. Each row is a `NavigationLink` to `ExerciseDetailView(info:, showsStart: false)`, built with
    the existing `ExerciseRow(info:)`.
  - Each row has a trailing swipe action, **Restore**, that sets `isArchived = false` on the `CustomExercise` with that id, then
    saves and reloads the catalog.
  - Empty state: "No archived exercises."
  - Title "Archived Exercises". Use `.inkList()` like the other lists.
- **`ProfileView.swift`, `SettingsView`, `RowGroup(title: "Library")`:** when `!catalog.archived.isEmpty`, add a `NavigationLink`
  row "Archived exercises", icon `archivebox`, showing the count and pushing `ArchivedExercisesView()`. Match the existing rows'
  style: copy the Body weight row's `HStack` pattern.

### 2e. Lock "Logged as" when used (`CustomExerciseEditor.swift`)

- In `load()`, for an existing exercise, set `@State private var usage = (workouts: 0, routines: 0)` from `Stats.usage`.
- `private var trackingLocked: Bool { existing != nil && usage.workouts + usage.routines > 0 }`
- **When locked:**
  - The "Logged as" `ValueRow` doesn't open the chooser. Show a `lock.fill` SF Symbol next to the value if `ValueRow` supports
    an accessory; otherwise just apply `.disabled(true)`. Don't put emoji in the text. VoiceOver must hear that it's locked,
    for example via `.accessibilityHint("Locked because this exercise has history")`.
  - Add a section footer: `"Locked because it's used in N workouts. To log it differently, make a new exercise."`. Use the same
    singular and plural wording as 2c, and mention routines too.
- **`save()`:** when locked, never change `exercise.tracking`. Guard this explicitly, even though the UI can't change it.

---

## 3. Streaks and the widget

### 3a. Unbounded, calendar-correct streaks (`Stats.swift`)

Replace `streak(_:)` and `longestStreak(_:)` with these. Keep the names; callers pass only `workouts`.

```swift
/// Start of the calendar week containing `date`.
static func weekStart(_ date: Date, calendar: Calendar) -> Date

/// Consecutive weeks with at least one finished workout, ending this week, or last week if this week has none yet.
static func streak(_ workouts: [Workout], now: Date = .now, calendar: Calendar = .current) -> Int

/// Longest run of consecutive weeks with at least one finished workout, over all history.
static func longestStreak(_ workouts: [Workout], calendar: Calendar = .current) -> Int
```

- **`weekStart`:** `calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)`.
- **Previous week's start:** `weekStart(calendar.date(byAdding: .day, value: -1, to: start)!, calendar:)`. Don't subtract
  7 × 86 400 seconds; going back one day and taking that week's start works across daylight saving changes.
- **Next week's start:** `weekStart(calendar.date(byAdding: .day, value: 7, to: start)!, calendar:)`.
- **Set of trained weeks:** `Set(workouts.filter(\.isFinished).map { weekStart($0.startedAt, calendar:) })`.
- **`streak`:**
  1. Let `current = weekStart(now)`.
  2. If `current` isn't in the set, move to the previous week. If that isn't in the set either, return 0.
  3. Walk back one week at a time while the week is in the set, counting.
- **`longestStreak`:** sort the set, then count runs where each week equals the next-week start of the one before. Return the
  longest run, or 0 if there are none.
- `weeks(_:count:now:volume:)` doesn't change. The 12-week chart still uses it.

### 3b. Widget: an empty snapshot, not sample data, when nothing is saved

- **`App/Shared/WidgetSnapshot.swift`:** add
  `static func empty(now: Date = .now, calendar: Calendar = .current) -> WidgetSnapshot`. It returns:
  - `streak` 0
  - 0 workouts and 0 volume this week
  - `unit` from `UserDefaults(suiteName: appGroup)?.string(forKey: "weightUnit") ?? "kg"`, or just `"kg"`, since the extension
    can't read the app's standard defaults
  - this week's seven days, all untrained, built like `placeholder`
  - `last`, `upNext`, `activeWorkoutName` and `activeSince` all nil
- **`App/Widgets/ProgressWidgets.swift`, `SnapshotProvider.entry(preview:)`:**
  - Snapshot present: unchanged.
  - Missing and `preview` (the widget gallery): `.placeholder` with `isPlaceholder: true`. Sample data is fine there.
  - Missing and not a preview: `.empty(now: .now)` with `isPlaceholder: false`.
- **Check that every widget view renders sensibly with `last == nil` and `upNext == nil`,** for every family in
  `ProgressWidgets.swift` and `LiftWidgets.swift`:
  - With no `upNext`, the Start button starts an empty workout via `LiftLink.start(routine: nil)`.
  - With no `last`, the "LAST" block is hidden.
  - Fix any view that force-unwraps them or shows a broken layout. Report what you found.

### 3c. Widget streak decays when weeks are missed

- **`WidgetSnapshot`:** add `var lastTrainedWeekStart: Date?`. It's optional, so old JSON files decode with nil.
- **`WidgetSync.update`:** set it to the week start of the most recent finished workout, or nil if there are none:
  `finished.max(by: { $0.startedAt < $1.startedAt }).map { Stats.weekStart($0.startedAt, calendar: .current) }`. Check how
  `finished` is sorted there; don't rely on `.first` unless it's sorted newest first.
- **Move `rolledOver(to:)`** from `ProgressWidgets.swift` into `WidgetSnapshot.swift`, so the app's tests can reach it. Make it
  `nonisolated func rolledOver(to now: Date, calendar: Calendar = .current) -> WidgetSnapshot`.
  - When the week has changed, reset the week as today and also set `streak = 0` unless
    `lastTrainedWeekStart` is the previous week's start relative to `now`, or later.
  - If `lastTrainedWeekStart` is nil, the streak becomes 0.
  - Within the same week nothing changes, as today.
- `WidgetSnapshot.swift` is compiled into both targets, so it can't use `Stats`. Write a tiny private `weekStart` helper there
  with the same definition as 3a.

---

## 4. Body weight (`App/Sources/Models/Body.swift`)

- **`BodyWeight.sync(_ context:)`** gains `defaults: UserDefaults = .standard`. If there is no weight measurement, call
  `defaults.removeObject(forKey: key)`. Otherwise set the latest value, as today.
- **`BodyWeight.migrateSetting(_ context:)`** gains `defaults: UserDefaults = .standard`. It now runs **once ever**:
  1. Use the flag key `"bodyweightSettingMigrated"`. If it's set, return.
  2. Otherwise run the existing logic, then set the flag to true, whether or not it inserted anything.
- Callers don't change; they use the defaults.

---

## 5. Monthly recap compares like with like (`App/Sources/Views/History/CalendarView.swift`)

Add to `Recap`:

```swift
/// The stretch of the previous month to compare `month` with. For the month containing `now`, the same days of last month:
/// from its first day up to the end of the day matching today's day of the month, clamped to the month's end. For a
/// finished month, the whole previous month.
static func comparisonWindow(for month: Date, now: Date, calendar: Calendar = .current) -> DateInterval?
```

- **`MonthRecapCard`'s caller** (around line 83): build `previous` from `comparisonWindow(for: month, now: .now)` and include
  workouts with `window.start <= startedAt < window.end`. Today it takes the whole previous month.
- **`MonthRecapCard` label:** pass a new `partial: Bool`, which is true when `month` contains `now`. The label reads
  `"… volume vs same days last month"` when partial and `"… volume vs last month"` otherwise.

---

## 6. A routine counts as done only when its workout is finished

- **`Records.swift`, `Workout`:** add `var routineID: UUID?`.
- **`WorkoutSession.start(_ routine:)`:**
  - Set `workout.routineID = routine.stableID()`.
  - Stop setting `routine.lastStartedAt` here.
  - Remove the `startedRoutine` property and its uses in `discard()` and `close()`; it's no longer needed.
  - Move the existing `guard self.workout == nil` check to the top of `start(_:)`, before anything is built, so a refused start
    changes nothing.
- **New helper in `WorkoutSession.swift`** (or `Stats.swift`), so it can be tested without a `WorkoutSession`:

  ```swift
  enum RoutineHistory {
      /// Stamps the routine a finished workout was started from as done at the workout's start time.
      @MainActor static func markDone(_ workout: Workout, in context: ModelContext)
  }
  ```

  If the workout has no `routineID`, do nothing. Otherwise fetch the `Routine` with `#Predicate { $0.uuid == id }`. If it's
  found, set `lastStartedAt = workout.startedAt`, unless it's already later. Don't save; the caller saves.
- **`WorkoutSession.finish`:** call `RoutineHistory.markDone(workout, in: context)` before its `context.saveOrLog()`.
- `discard()` no longer touches routines.
- Workouts started from a routine before this update have no `routineID`. Their routine was already stamped at start, so
  nothing more is needed.

---

## 7. CSV (`App/Sources/Models/CSVTransfer.swift`)

### 7a. Choose the slash-date order once per file

- Add `static func dayFirst(_ samples: [String], locale: Locale = .current) -> Bool`:
  - Look only at samples matching `^\s*(\d{1,2})/(\d{1,2})/\d{2,4}`.
  - If any first number is greater than 12, return true.
  - Else, if any second number is greater than 12, return false.
  - Else, return whether `DateFormatter.dateFormat(fromTemplate: "dMy", options: 0, locale: locale)` puts the day before the
    month: find the index of the first "d" and of the first "M".
- Change `parseDate(_ text: String)` to `parseDate(_ text: String, dayFirst: Bool = false)`. It tries the existing formatters,
  but uses only `"dd/MM/yyyy HH:mm"` when `dayFirst` and only `"MM/dd/yyyy HH:mm"` otherwise. The other formats don't change.
- In `parseHevy` and `parseStrong`, gather the date column for every row first (`start_time` for Hevy, `date` for Strong), work
  out `dayFirst` once, and pass it to every `parseDate` call in that file, `end_time` included.

### 7b. Formula-safe export, with a reversible import

- Add `enum CSVText`:

  ```swift
  /// Prefixes text that a spreadsheet would run as a formula (=, +, -, @, tab, CR) with an apostrophe.
  static func escape(_ text: String) -> String
  /// Undoes `escape`: drops a leading apostrophe that's followed by one of those characters.
  static func unescape(_ text: String) -> String
  ```

- **`WorkoutExporter.csv`:** apply `escape` to the **text** columns only: title, description, exercise_title and
  exercise_notes. Never apply it to numbers or dates.
- **Importers:** apply `unescape` to the workout title, notes, exercise name and exercise notes they read, for both Hevy and Strong.

---

## 8. "Least assistance" chart metric (`App/Sources/Views/Exercises/ExerciseProgressChart.swift`)

- Add `case leastAssistance = "Least assistance"` to `ProgressMetric`.
- `available(for: .assistedReps)` returns `[.mostReps, .totalReps, .leastAssistance]`. `.heaviest` is no longer offered for
  assisted exercises.
- `value(.leastAssistance)` is `sets.filter { ($0.reps ?? 0) > 0 }.compactMap(\.weight).min().map(unit.fromKg)`. A logged 0 kg
  (unassisted) counts and is the best value.
- `format(.leastAssistance)` uses the same text as `.heaviest`.
- If a saved metric selection persists anywhere (`@State` only today), nothing else is needed.

---

## Tests

Add `App/Tests/Batch2Tests.swift` (Swift Testing). Use the in-memory container pattern from `Batch1Tests.swift`, and keep the
container alive for the whole test. For `UserDefaults`, use `UserDefaults(suiteName: "batch2-\(UUID())")!` and clean it up
with `removePersistentDomain`.

**Supersets**
1. **Joining a superset that isn't next to it:** start with `[A, X, B(g1), C(g1)]` and call `superset(A, with: B)`. The order
   becomes `[X, B, C, A]`, all of B, C and A are in g1, and X has no group.
2. **Neither in a superset:** `[A, X, B]` with `superset(A, with: B)` gives `[A, B, X]`, with A and B grouped.
3. **Undo restores the partner:**
   - Start with `[A(g1), B(g1), C]` and call `removeForUndo(A)`. B now has no group.
   - Call `restore(snapshot)`. The order is `[A, B, C]`, A and B are in the same group, and C has none.

**Custom exercises**

4. **Catalog with an archived custom:** use `ExerciseCatalog()`, which loads the app bundle's built-ins in the test host, and
   one archived plus one active custom in the context, then call `reloadCustom`.
   - `exercises` contains the active custom and not the archived one.
   - `archived` contains only the archived one.
   - `catalog[archivedID]` resolves, with `isArchived == true` and the right tracking.
   - `name(archivedID)` is its real name.
5. **`Stats.usage`:** an exercise used in two sets of one workout, one other workout and one routine gives
   `(workouts: 2, routines: 1)`. An unused id gives `(0, 0)`.

**Streaks.** Build workouts at chosen dates. Use `Calendar(identifier: .gregorian)` with `firstWeekday` set and a fixed
`timeZone`.

6. **Training this week and the two weeks before:** the streak is 3. With a gap two weeks back, it's 1.
7. **This week empty, last week trained:** it counts. With both this week and last week empty, the streak is 0.
8. **150 consecutive weeks:** `streak` is 150 and `longestStreak` is 150, with no cap.
9. **`firstWeekday` matters:** with workouts on Sunday 2026-11-29 and Monday 2026-11-30, a Monday-first calendar puts them in two
   different weeks and a Sunday-first calendar puts them in one. Check `longestStreak`, or `weekStart` directly.
10. **Daylight saving:** with time zone America/New_York, consecutive weeks across 8 Mar 2026 and across 1 Nov 2026 count as
    consecutive.
11. **Year boundary:** weeks spanning 2026-12-28 to 2027-01-10 are consecutive.

**Widget**

12. **`rolledOver`:**
    - **Same week:** unchanged.
    - **Next week, last trained the week before:** the streak is kept and the days are reset.
    - **Two weeks later:** the streak is 0.
    - **`lastTrainedWeekStart` nil, week changed:** the streak is 0.
13. **`WidgetSnapshot.empty`:** streak 0, 7 days all untrained, `last` and `upNext` nil.

**Body weight**

14. **No weigh-ins:** `sync` removes the key.
15. **`migrateSetting`:**
    - With a stored value, no measurements and no flag, it inserts one weigh-in.
    - After deleting it and calling `sync`, then calling `migrateSetting` again, nothing is inserted.

**Recap**

16. **`comparisonWindow`:**
    - Month Dec 2026 with now 2 Dec 2026 15:00 gives [1 Nov 00:00, 3 Nov 00:00).
    - Month Mar 2027 with now 31 Mar 2027 gives [1 Feb 2027, 1 Mar 2027), clamped.
    - Month Oct 2026 with now 2 Dec 2026 gives the whole of September 2026.

**Routines**

17. **`RoutineHistory.markDone`:**
    - A workout with `routineID` equal to a routine's `uuid` sets the routine's `lastStartedAt` to `workout.startedAt`.
    - A workout with no `routineID` changes nothing.
    - It never moves `lastStartedAt` backwards.

**CSV**

18. **`dayFirst`:**
    - `["03/04/2026 10:00", "25/04/2026 10:00"]` gives true.
    - `["04/25/2026 10:00"]` gives false.
    - `["03/04/2026 10:00"]` gives false with `en_US` and true with `en_GB`.
19. **A Strong CSV with dd/MM dates:** using the format in the existing `ImportExportTests.swift`, a file whose rows include
    `25/04/2026 10:00` and `03/04/2026 09:00` imports 3 April for the second row, not 4 March.
20. **Escaping:**
    - Export a finished workout named `=SUM(1)` with notes `+note`. The CSV has the fields `'=SUM(1)` and `'+note`.
    - Numeric columns are unchanged.
    - Importing that CSV through the Hevy parser gives back the name `=SUM(1)`.
    - `escape("Push")` is unchanged.

**Chart**

21. **`ProgressMetric`:**
    - `available(for: .assistedReps)` is `[.mostReps, .totalReps, .leastAssistance]`.
    - With sets 30 × 8, 20 × 6, a nil weight × 5 and 10 × 0 reps, `value(.leastAssistance)` is 20 kg.
    - With a 0 kg × 5 set added, it's 0.

---

## Order of work

1. Schema additions (`isArchived`, `routineID`).
2. Supersets (1a, 1b).
3. Streaks (3a).
4. Widget (3b, 3c).
5. Body weight (4).
6. Recap (5).
7. Routines (6).
8. CSV (7).
9. Chart (8).
10. Custom exercises (2a–2e).
11. Tests.
12. `xcodegen`, then the full build and tests. Fix every failure.

## Build and test commands

From the repo root:

```bash
cd App && xcodegen && xcodebuild test -project Lift.xcodeproj -scheme Lift \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' 2>&1 | tee /tmp/batch2-test.log | tail -60
grep -E "✘|error:|TEST (SUCCEEDED|FAILED)|Test run with" /tmp/batch2-test.log
grep "warning:" /tmp/batch2-test.log | grep -v CoreData | sort -u
cd ../StickKit && swift test 2>&1 | tail -3
```

The widget extension builds as part of the Lift scheme. A widget compile error fails the build.

Baseline: 59 app tests in 16 suites, and 19 StickKit tests.

## Acceptance criteria

1. The build succeeds, including the widget extension. `** TEST SUCCEEDED **`. At least 59 + 21 test cases. StickKit has 19
   tests.
2. Only the two schema properties in the table above are added. `git diff` (via the throwaway index) of `Records.swift` shows no
   other stored-property change.
3. `Stats.streak` and `Stats.longestStreak` contain no fixed week count: no `count: 104` and no `520`.
4. `SnapshotProvider` never returns `.placeholder` for a non-preview entry.
5. `rolledOver` lives in `App/Shared/WidgetSnapshot.swift`.
6. `WorkoutSession` has no `startedRoutine`. `start(_:)` doesn't write `lastStartedAt`, and `finish` calls
   `RoutineHistory.markDone`.
7. `ExerciseCatalog.exercises` never contains an archived custom, and `catalog[id]` resolves archived ones.
8. **Deleting a custom exercise in use only archives it:**
   - `ExerciseDetailView` calls `context.delete` on a `CustomExercise` only when `Stats.usage` is (0, 0).
   - `CustomExerciseEditor.save()` can't change `tracking` when it's locked.
9. Exported CSV text fields are escaped, numeric fields aren't, and import unescapes them.
10. No new compiler warnings in files this batch touches.
11. Only the files listed below changed, checked with the throwaway-index `--stat`.

## Files this batch may change

- `App/Sources/Models/Records.swift`: the two schema properties only
- `App/Sources/Models/WorkoutEditor.swift`: `superset`, `ExerciseSnapshot`, `removeForUndo(_ entry:)` and `restore(_ snapshot: ExerciseSnapshot)`
- `App/Sources/Models/Stats.swift`: `weekStart`, `streak`, `longestStreak` and `usage`
- `App/Sources/Models/Catalog.swift`: `ExerciseInfo.isArchived` and `ExerciseCatalog`
- `App/Sources/Models/Body.swift`: `BodyWeight`
- `App/Sources/Models/WorkoutSession.swift`: routine stamping and `RoutineHistory`
- `App/Sources/Models/WidgetSync.swift`
- `App/Sources/Models/CSVTransfer.swift`
- `App/Shared/WidgetSnapshot.swift`
- `App/Widgets/ProgressWidgets.swift` and `App/Widgets/LiftWidgets.swift`: only what 3b and 3c need
- `App/Sources/Views/Exercises/ExerciseDetailView.swift`, `CustomExerciseEditor.swift` and `ExerciseProgressChart.swift`
- `App/Sources/Views/Exercises/ArchivedExercisesView.swift`: **new**
- `App/Sources/Views/Profile/ProfileView.swift`: the Settings Library row only
- `App/Sources/Views/History/CalendarView.swift`: the recap comparison only
- `App/Tests/Batch2Tests.swift`: **new**
- Existing tests: only if a signature change forces it

## Do not touch

- `StickKit/`, `Exercises/`, `App/project.yml`, `App/Config/`, `App/DESIGN.md`, `App/AUDIT.md`, `README.md`
- Batch 1 code, except where a listed change requires it: `WorkoutEditSession.swift`, the keypad, `EditableNumber` and the edit
  flow
- The product owner's uncommitted design work: the finish-screen celebration, inline rest bar, streak card and stat tiles. One
  exception: if `ProfileView`'s streak card calls `Stats.streak` or `longestStreak`, it keeps working through the unchanged call
  shape.
- `HealthSync.swift` and `LiftIntents.swift`
- git state: no commit, stash, reset, checkout or branch. The throwaway-index diff above is fine.

If anything here is wrong when you read the code (a line has moved, a view lacks an API, a test can't be written as described),
make the smallest change that meets the intent, and **list it under "Deviations"** in your report.
