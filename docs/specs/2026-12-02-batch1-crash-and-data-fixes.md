# Batch 1: crash and data-corruption fixes

- **Date:** 2 Dec 2026
- **Status:** ready to implement
- **App:** Spotter (code name Lift), `App/`. SwiftUI + SwiftData, iOS 26.1, Swift 6, default actor isolation is MainActor.

## Baseline (read this first)

The working tree already had uncommitted design work before this batch: a finish-screen celebration, an inline rest bar, a Profile
streak card and stat-tile units. That work is **not** part of this batch. It's pinned as the git ref `refs/spotter/batch1-base`.

To see only this batch's changes, diff against that ref, not `HEAD`:

```bash
git diff refs/spotter/batch1-base            # tracked files changed by this batch
git status --short                           # also shows new, untracked files from this batch
```

Don't commit, stash, reset or otherwise touch git state.

## Goal

Fix six defects that crash the app or save wrong data:

1. The rest countdown crashes the app once a rest has ended.
2. In comma-decimal locales (German, French and others), number fields turn 62.5 into 625, and that wrong value is saved.
3. Cancel on Edit Workout can't undo once anything else saves the shared database context.
4. Replacing an exercise mid-workout turns already-ticked sets into sets of the new exercise, which creates false records.
5. The custom keypad can keep writing to a set that was deleted. After exercises are reordered, Next and Complete set can jump to
   the wrong set.
6. Assisted exercises (assisted pull-up, assisted dips) report records for using *more* assistance.

## Non-goals (leave for later batches)

- Any performance work: the 30 fps `TimelineView`s, the caches, Metal views, or work done in view bodies.
- Stable `UUID` keys for `WorkoutSet`. The temporary `persistentModelID` row key stays.
- Supersets dissolving when you join a non-adjacent superset, and undo-of-removal breaking a superset (`WorkoutEditor.superset`
  and `restore(_ ExerciseSnapshot)`).
- The progress chart's "Heaviest weight" metric for assisted exercises (`ExerciseProgressChart.swift`).
- Changes to the SwiftData schema. Add **no** stored properties to any `@Model`.
- Visual or design changes beyond what is listed here.

## User-visible behaviour after this batch

| # | Situation | Before | After |
|---|---|---|---|
| 1 | The rest reaches 0:00 while the logger, the Workout tab's minimised bar, the rest stage or the keypad is on screen | Can crash | Shows 0:00 until the rest clears, with no crash |
| 2 | Phone set to German; a set or routine holds 62.5 kg | A field shows "625" and can save 625 | Field shows "62,5" and saves 62.5 |
| 2 | Phone set to English; a previous set was 1,250 lb | The ± keys start from 1.25 | They start from 1250 |
| 3 | Edit a past workout, something else saves (a Health weigh-in import, a live workout's tick, a Siri intent), then Cancel | Edits are already saved, so Cancel does nothing | Cancel discards every edit |
| 3 | A workout is in progress while a past one is edited | The live workout's autosave is switched off during the edit | Live autosave is unaffected |
| 4 | Live workout: Bench has 3 ticked sets and 1 unticked; Replace with Dumbbell Fly | All 4 sets become Fly sets, and the ticked ones keep 100 kg | Bench keeps its 3 ticked sets. Fly is inserted right after it with the unticked set (emptied) and takes Bench's superset slot. |
| 4 | Live workout: nothing ticked yet; Replace | Swaps in place | Unchanged: swaps in place, values cleared |
| 4 | Editing a finished workout; Replace with an exercise tracked the same way (weight × reps → weight × reps) | All values wiped | Values kept |
| 4 | Editing a finished workout; Replace with a different tracking type | All values wiped | Unchanged: values wiped |
| 5 | Keypad open on a set; that set or its exercise is deleted | The keypad stays open and digits write to the deleted object | The keypad closes |
| 5 | Exercises reordered, then Next / Complete set | Can jump to a set in another exercise | Moves within the right exercise |
| 6 | Assisted pull-up with 20 kg assistance, then 30 kg × same reps | "Heaviest weight" and "Best est. 1RM" records | No record. A record only for more reps, which matches the live logger's badge. |

The two Replace behaviours above were decided by the product owner on 2 Dec 2026.

---

## Fix 1: rest countdown crash

### Cause

`Text(timerInterval: Date.now...end, countsDown: true)` creates a `ClosedRange<Date>`. Once `Date.now > end`, building that range
traps, because the lower bound is above the upper bound. `WorkoutSession.restEnd` is only cleared when `restTask` wakes up, which
is often a little after `end`. Any redraw in that gap crashes the app. The inline rest bar redraws 30 times a second, so it hits the
gap almost every time.

### Change

Add to `App/Sources/Models/WorkoutSession.swift`, at file scope after `RestNotificationDelegate`:

```swift
extension Date {
    /// From `now` until this date, for `Text(timerInterval:)`. Once this date has passed it's the empty range at this date
    /// (the text shows 0:00), because `now...self` would trap with the lower bound above the upper.
    func countdownRange(from now: Date = .now) -> ClosedRange<Date> {
        min(now, self)...self
    }
}
```

Replace **every** `Date.now...<date>` timer range with `<date>.countdownRange()`. There are exactly six (check with
`grep -rn 'timerInterval: Date.now' App/Sources` afterwards; it must print nothing):

| File:line (at baseline) | Before | After |
|---|---|---|
| `App/Sources/Design/Keypad.swift:155` | `Date.now...restEnd` | `restEnd.countdownRange()` |
| `App/Sources/Views/RootView.swift:119` | `Date.now...end` | `end.countdownRange()` |
| `App/Sources/Views/Workout/WorkoutLog.swift:724` (InlineRestBar label) | `Date.now...end` | `end.countdownRange()` |
| `App/Sources/Views/Workout/WorkoutLog.swift:746` (InlineRestBar accessibilityValue) | `Date.now...end` | `end.countdownRange()` |
| `App/Sources/Views/Workout/WorkoutLog.swift:1063` (RestTimerBar) | `Date.now...end` | `end.countdownRange()` |
| `App/Sources/Views/Workout/WorkoutLog.swift:1126` (RestStage) | `Date.now...end` | `end.countdownRange()` |

At `Keypad.swift:152` the `if let restEnd, restEnd > .now` guard stays as it is.

---

## Fix 2: number fields in comma-decimal locales

### Cause

- `WeightUnit.format(_ value: Double)` (`Units.swift:45`) is a **display** formatter. It follows the locale, so German gets
  "62,5" and English gets "1,250" with grouping.
- `KeypadController.format` (`Keypad.swift:123`) and `SystemNumberField.format` (`WorkoutLog.swift:1043`) build **editable** text
  by calling it and then deleting every comma, which turns "62,5" into "625". `SystemNumberField` parses that text back on appear
  (`onChange(of: text)`) and writes 625 into the binding.
- Placeholders are built with display formatters (`unit.number`, `WeightUnit.format`, which include grouping) and then parsed with
  `Double(placeholder.replacingOccurrences(of: ",", with: "."))`. So "1,250" becomes 1.25.

### Rule

Editable number text never has grouping. Its decimal mark is the locale's, if that's `,` or `.`, and `.` otherwise. Parsing
accepts either `,` or `.` as the decimal mark. Display formatting (`WeightUnit.format`, `number`, `formatEstimate`,
`formatTotal`) **does not change**.

### New type

Add to `App/Sources/Models/Units.swift`, after `enum WeightUnit`:

```swift
/// Text for number fields the user edits: no grouping, locale decimal mark ("62,5" in German, "62.5" in English),
/// at most two decimals. `WeightUnit.format` is for display and must not be parsed.
enum EditableNumber {
    private static let posix = Locale(identifier: "en_US_POSIX")

    /// The decimal mark editable text uses: the locale's when it's "," or ".", else ".".
    static func decimalSeparator(_ locale: Locale = .current) -> String {
        let separator = locale.decimalSeparator ?? "."
        return separator == "," ? "," : "."
    }

    /// 62.5 → "62,5" (de) / "62.5" (en); 1250 → "1250"; 100.0 → "100"; 0.3333 → "0.33". Rounds to 2 dp like WeightUnit.
    static func format(_ value: Double, locale: Locale = .current) -> String {
        let rounded = (value * 100).rounded() / 100
        let text = rounded.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(posix))
        let separator = decimalSeparator(locale)
        return separator == "." ? text : text.replacingOccurrences(of: ".", with: separator)
    }

    /// Accepts ASCII digits with at most one decimal mark, "," or ".". Leading/trailing whitespace is ignored.
    /// "62,5" and "62.5" → 62.5, ".5" → 0.5, "5." → 5. Returns nil for "", "–", "1.2.3", "1,2.5", "abc", "-3", or a non-finite value.
    static func parse(_ text: String) -> Double? {
        let normalized = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard normalized.contains(where: \.isNumber),
              normalized.allSatisfy({ ($0.isASCII && $0.isNumber) || $0 == "." }),
              normalized.filter({ $0 == "." }).count <= 1,
              let value = Double(normalized), value.isFinite else { return nil }
        return value
    }
}
```

### Call-site changes

**`App/Sources/Design/Keypad.swift` (`KeypadController`)**

- Add a stored property `let decimalSeparator: String` and `init(decimalSeparator: String = EditableNumber.decimalSeparator())`.
  `@Observable` classes can have an explicit init. The existing call sites (`KeypadController()`) keep compiling.
- `key(_ digit:)`: the panel still passes `"."` for the decimal key. Inside, map it to `decimalSeparator`:
  - The decimals check becomes `guard field.decimals, !next.contains(decimalSeparator) else { return }`.
  - When `next` is empty, it becomes `"0"`, then the separator is appended.
  - The two-decimal limit looks for `decimalSeparator` instead of `"."`.
  - The leading-zero rule becomes `!next.hasPrefix("0" + decimalSeparator)`.
- `private func set(_:)`: `field.value.wrappedValue = EditableNumber.parse(new)`. It no longer uses `Double(new)`, which fails for
  "62,5".
- `static func format(_ value: Double) -> String` becomes `EditableNumber.format(value)`.
- `KeypadPanel`: the decimal key is still `digit(".")` for the action, but its **label** shows `controller.decimalSeparator`. Change
  `digit(_:)` to `digit(_ d: String, label: String? = nil)` and pass `label: controller.decimalSeparator` for the decimal key. Its
  `accessibilityLabel` is "Decimal point".

**`App/Sources/Views/Workout/WorkoutLog.swift`**

- `SetFields` placeholders: use the editable formatter so they can be parsed back.
  - Line 805: `previous?.weight.map { EditableNumber.format(unit.fromKg($0)) } ?? "0"`
  - Line 821: `previous?.distance.map { EditableNumber.format(unit.fromMetres($0)) } ?? "0"`
  - Line 825: `previous?.seconds.map { EditableNumber.format(Double($0) / 60) } ?? "0"`
  - The reps and seconds placeholders (`String.init`) stay as they are.
- `KeypadNumberField`: at line 939, `value ?? EditableNumber.parse(placeholder) ?? 0`. At line 951,
  `placeholder: EditableNumber.parse(placeholder)`.
- `SystemNumberField`:
  - `static func format(_ value: Double?) -> String` returns `value.map { EditableNumber.format($0) } ?? ""`.
  - Lines 1027, 1032 and 1037: replace each `Double(x.replacingOccurrences(of: ",", with: "."))` with `EditableNumber.parse(x)`.

**`App/Sources/Views/Workout/Calculators.swift`**: lines 92 and 224 are placeholders for editable fields. Use
`EditableNumber.format(...)` in place of `WeightUnit.format(...)` there. Leave the display texts at lines 113, 119 and 238 alone.

Don't change `WeightUnit.format` or any other display formatting, and don't touch `CSVTransfer.swift`.

---

## Fix 3: Edit Workout isolated in its own context

### Cause

`EditWorkoutView` edits the workout in the **shared main** `ModelContext`, with `autosaveEnabled = false`, and Cancel calls
`context.rollback()`. Other code saves that same context during the edit and commits the half-finished changes:

- `HealthSync.importWeights` runs when the app returns to the foreground (`RootView.swift:49`).
- `WorkoutSession.toggle`, when a live workout is in progress.
- The Siri intents in `LiftIntents.swift`.

Switching off autosave also stops autosave for a live workout.

### New file: `App/Sources/Models/WorkoutEditSession.swift`

```swift
import Foundation
import SwiftData

/// Editing a finished workout in a private context, so nothing reaches the store (or the rest of the app) until Save,
/// and Cancel can always throw the edits away, whatever else saves meanwhile.
@MainActor
final class WorkoutEditSession {
    /// The copy being edited. Belongs to `context`, not the main context.
    let workout: Workout
    let editor: WorkoutEditor
    private let context: ModelContext

    /// Nil when the workout is no longer in the store (deleted elsewhere). `original` must already be saved.
    init?(editing original: Workout, container: ModelContainer) {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let id = original.persistentModelID
        var descriptor = FetchDescriptor<Workout>(predicate: #Predicate { $0.persistentModelID == id })
        descriptor.fetchLimit = 1
        guard let copy = try? context.fetch(descriptor).first else { return nil }
        self.context = context
        self.workout = copy
        self.editor = WorkoutEditor(workout: copy, context: context, isLive: false)
    }

    var hasChanges: Bool { context.hasChanges }

    /// Drops unticked sets and empty exercises, sets the end from the length in minutes (at least 1) and saves to the store.
    func save(durationMinutes: Double?) {
        editor.removeUnfinished()
        workout.endedAt = workout.startedAt.addingTimeInterval(max(durationMinutes ?? 1, 1) * 60)
        context.saveOrLog()
    }

    /// After `save`: replaces the copy in Apple Health and saves the new Health ID.
    func resaveToHealth() async {
        await HealthSync.shared.resave(workout)
        context.saveOrLog()
    }

    /// Throws every unsaved edit away.
    func discard() {
        context.rollback()
    }
}
```

If `#Predicate { $0.persistentModelID == id }` fails to compile or fails at runtime on iOS 26.1, use
`context.model(for: id) as? Workout`. Before using that, check that the result's `modelContext` is non-nil and that reading
`startedAt` doesn't fault. Report which approach you used.

### Rewrite `App/Sources/Views/History/EditWorkoutView.swift`

- **State:**
  - Keep `let workout: Workout`. This is the main-context object passed in from `HistoryView`, which doesn't change.
  - Replace `@State private var editor: WorkoutEditor?` with `@State private var session: WorkoutEditSession?`.
  - Add `@State private var initialMinutes: Double?`.
  - Keep `minutes`, `keypad` and `overlay`.
- **`onAppear`:**
  - `guard session == nil else { return }`
  - `context.saveOrLog()`, so the store holds the latest main-context state.
  - `guard let made = WorkoutEditSession(editing: workout, container: context.container) else { dismiss(); return }`
  - `session = made`
  - `minutes = (made.workout.duration / 60).rounded()`
  - `initialMinutes = minutes`
- **Remove** both `context.autosaveEnabled = false` and the `.onDisappear { context.autosaveEnabled = true }`. The main context
  is never put into a special mode now.
- **`content(_ session: WorkoutEditSession)`:**
  - Bind to `session.workout`, the edit copy, with `@Bindable var workout = session.workout`.
  - Pass `session.editor` to `WorkoutLogList`.
  - `onToggle` calls `session.editor.toggle(...)`.
- **Cancel:**
  - `let changed = session.hasChanges || minutes != initialMinutes`
  - If nothing changed, `dismiss()`.
  - Otherwise use the same confirm sheet as today, and on confirm call `session.discard()` then `dismiss()`.
- **Save:**
  - `dismissKeyboard()`
  - `session.save(durationMinutes: minutes)`
  - `Task { await session.resaveToHealth() }`
  - `dismiss()`
- Do **not** add `.modelContext(...)` to the view tree. Views in the sheet that use `@Environment(\.modelContext)` should keep the
  main context: `CustomExerciseEditor`, which creates custom exercises independently of the edit, and `ExerciseDetailView`, which
  is read-only. `WorkoutLogList` uses `editor.context` for its history lookups, which is the edit context.
- `HistoryView` doesn't change. Its `onDismiss` recomputes records through the main context, which sees the saved edits because
  SwiftData merges saves between contexts of the same container. A test below checks this.

---

## Fix 4: Replace exercise

### `App/Sources/Models/WorkoutEditor.swift`

Replace `func replace(_ entry: WorkoutExercise, with info: ExerciseInfo)` with:

```swift
/// Swaps an exercise for another.
/// - Live, with sets already ticked: those stay logged as the old exercise. The new one is inserted right after it, in the
///   same superset, and takes over the unticked sets with their values cleared (or one empty set if every set was ticked).
/// - Live, nothing ticked: swaps in place and clears the values.
/// - Editing a finished workout: swaps in place, keeping the numbers when both exercises are tracked the same way
///   (`previousTracking == info.tracking`), clearing them otherwise (including when the old exercise is unknown).
func replace(_ entry: WorkoutExercise, with info: ExerciseInfo, previousTracking: Tracking?)
```

Implementation requirements:

- **Clearing values** means setting `weight`, `reps`, `seconds`, `distance` and `rpe` to nil. `kind` and `completed` are kept. Add
  a `private func clearValues(_ set: WorkoutSet)` helper.
- **Live, with ticked sets** (`isLive && entry.sets.contains(where: \.completed)`):
  1. `let open = entry.orderedSets.filter { !$0.completed }`
  2. Create `let new = WorkoutExercise(exerciseID: info.id, order: 0, restSeconds: entry.restSeconds, supersetGroup: entry.supersetGroup)`.
     The old entry **keeps** its `supersetGroup` too. Both stay in the group, next to each other, so the superset stays one
     unbroken run and `normalizeSupersets` keeps it. The old entry has no open sets, so `WorkoutSession.nextExercise` skips it.
  3. Move each open set to `new`: `entry.sets.removeAll { $0 == set }`, then `clearValues(set)`, then `new.sets.append(set)`. Move
     the existing objects; don't copy them.
  4. If `new.sets` is empty, set `new.sets = [WorkoutSet(order: 0)]`. It isn't completed, because this is live.
  5. Renumber the sets of both entries (`renumberSets`).
  6. `var list = workout.orderedExercises`, then insert `new` at `list.firstIndex(of: entry)! + 1`. Use a guard and fall back to
     appending; don't force-unwrap. Then `workout.exercises.append(new)` and `reorder(list)`.
  7. Notes stay on the old entry. The new one starts with empty notes.
- **Live, nothing ticked:** `entry.exerciseID = info.id` and `clearValues` on every set.
- **Not live:** `entry.exerciseID = info.id`. If `previousTracking != info.tracking` (nil counts as different), `clearValues` on
  every set.

### `App/Sources/Views/Workout/WorkoutLog.swift` (`WorkoutLogList`)

- Line 85 becomes `editor.replace(entry, with: info, previousTracking: catalog[entry.exerciseID]?.tracking)`.
- In `handle(_:_:)`, `case .replace:` first calls `keypad?.close()`, then sets `replacing = entry`.

---

## Fix 5: keypad bound to deleted or moved sets

### `App/Sources/Models/Records.swift`

Add after `final class WorkoutSet`:

```swift
extension WorkoutSet {
    /// Still part of a workout: not deleted, and its exercise not removed from the workout.
    var isAttached: Bool {
        guard !isDeleted, modelContext != nil, let exercise, !exercise.isDeleted, exercise.workout != nil else { return false }
        return true
    }
}
```

Explanation for the reviewer: `WorkoutEditor.remove(_ entry:)` removes the entry from `workout.exercises`, which sets
`entry.workout` to nil, and then deletes it. Its sets are only cascade-deleted at save time, so the `exercise.workout` check is
what catches them before then.

### `App/Sources/Design/Keypad.swift`

- `KeypadController.Field`: add `let isAlive: () -> Bool` as the last stored property.
- `KeypadMeta`: add `let isAlive: () -> Bool` as the last property.
  - `KeypadSlot.meta(...)` passes `isAlive: { set.isAttached }`.
  - `KeypadNumberField.field` passes `isAlive: meta.isAlive`.
- `KeypadController`:
  - `key`, `backspace` and `step`: if `active` is nil, return. If `!active.isAlive()`, call `close()` and return without writing.
    `backspace` currently has no guard, so add one.
  - `next()` and `completeSet()`: if the current field isn't alive, call `close()` and return. Filter candidates with
    `$0.isAlive()`.
  - Add a new method `func closeIfDetached()`: if `active` is set and `!active.isAlive()`, call `close()`.
  - Keep `unregister(_:)` as it is. It must **not** close the pad, because rows also disappear when scrolled off screen.
- `KeypadNumberField` (`WorkoutLog.swift`): keep `.onAppear { controller.register(field) }` and add:
  ```swift
  .onChange(of: meta.order) { controller.register(field) }
  .onChange(of: meta.title) { controller.register(field) }
  ```
  `register` already replaces `active` when the ids match, so an open field picks up its new order as well.

### Closing the pad right after deletions (`WorkoutLog.swift`)

- `ExerciseLogSection`: add `@Environment(\.keypad) private var keypad`. In the swipe-delete action, after `editor.removeForUndo(set, from: entry)`,
  call `keypad?.closeIfDetached()`.
- `WorkoutLogList.handle(.remove)`: after `editor.removeForUndo(entry)`, call `keypad?.closeIfDetached()`.

---

## Fix 6: records for assisted exercises

`weight` on an assisted exercise is the assistance, so more of it is worse. It must not feed "Heaviest weight", the estimated 1RM
or set volume.

### `App/Sources/Models/Stats.swift`

- `ExerciseRecords`: replace `init(sets:)` with `init(sets: [WorkoutSet], tracking: Tracking)`, with **no default**, so the
  compiler finds every caller. For `.assistedReps`, set `heaviest`, `bestOneRepMax` and `bestSetVolume` to nil. Everything else is
  computed exactly as today, for every tracking type.
- `newRecords(in:context:)` becomes `newRecords(in workout: Workout, context: ModelContext, tracking: (String) -> Tracking)`.
  Build both `ExerciseRecords` with `tracking(entry.exerciseID)`. The rest of the logic doesn't change. The existing
  `now.heaviest == nil` gate means assisted exercises get reps (and hold) checks.
- `improvedExercises(in:history:)` becomes `improvedExercises(in:history:tracking: (String) -> Tracking)`. Pass
  `tracking(entry.exerciseID)` to both `ExerciseRecords` constructions.

### Callers

Use `{ catalog[$0]?.tracking ?? .weightReps }` wherever a closure is needed. That fallback is today's behaviour for unknown ids.

| Caller | Change |
|---|---|
| `FinishWorkoutView.swift:191` | Pass `tracking:`. The view already has `@Environment(ExerciseCatalog.self) private var catalog` (check that it's the struct in scope at line 191; add it if not). |
| `HistoryView.swift:209, 211` | Pass `tracking:`. Check which struct these lines are in, and add the catalog environment if that struct lacks it. |
| `CalendarView.swift:36` (`Recap.init`) | Pass `tracking: { catalog[$0]?.tracking ?? .weightReps }`. `catalog` is already a parameter. |
| `CalendarView.swift:287` | `ExerciseRecords(sets: ..., tracking: catalog[item.id]?.tracking ?? .weightReps)` |
| `ExerciseDetailView.swift:171, 212` | `ExerciseRecords(sets: ..., tracking: info.tracking)` |
| `WorkoutLog.swift:77` | `ExerciseRecords(sets: ..., tracking: catalog[id]?.tracking ?? .weightReps)` |
| `Tests/LogicTests.swift:162-165` | Pass `tracking: { _ in .weightReps }`. Every exercise in that test is weight × reps or a hold, so the expectations don't change. |

`ExerciseLogSection.isRecord` already handles assisted exercises correctly. Don't change it.

---

## Amendments after review round 1 (these supersede the sections above where they conflict)

### A1. Fix 3: Save writes the copy onto the original (replaces the save path)

**Why it changed:** a test (`mainContextObjectsSeeTheSave`) showed something the original design got wrong. When a sibling
`ModelContext` saves, main-context objects that are already loaded don't pick up the change, even 200 ms later. `HistoryView`'s
detail holds the main-context `Workout`, so after Save it showed the old name and sets. Its `onDismiss` record recompute read the
same stale data.

**New design:** the edit still happens in the private context. Cancel throws it away, exactly as before. Save **never saves the
private context**. It writes the edited values onto the **original main-context workout** and saves the main context. Every main
-context reader then sees the result straight away, because those are the objects that changed.

`WorkoutEditSession` changes:

- Store the original: `private let original: Workout`, the main-context object passed to `init`.
- Add `enum EditError: Error { case workoutGone }`.
- **Save** is `func save(durationMinutes: Double?) throws`, in this order:
  1. `editor.removeUnfinished()`, on the private copy.
  2. Check the original still exists: `guard let target = original.modelContext, !original.isDeleted else { throw EditError.workoutGone }`.
  3. Copy the scalar fields onto `original`: `name`, `notes` and `startedAt`. Set
     `endedAt = startedAt + max(durationMinutes ?? 1, 1) * 60`. Leave `healthID` as it is.
  4. Rebuild the exercises:
     - Delete every exercise in `original.exercises` with `target.delete(_:)`, then set `original.exercises = []`. The sets go
       with them, because they cascade.
     - For each `copyEntry` in `workout.orderedExercises` (the copy), create a new `WorkoutExercise` with the same `exerciseID`,
       `order`, `restSeconds`, `supersetGroup` and `notes`. Its `sets` are
       `copyEntry.orderedSets.enumerated().map { WorkoutEditor.SetSnapshot($1, index: $0).make(order: $0) }`.
     - Append each new entry to `original.exercises`.
  5. `try target.save()`. If this throws, call `target.rollback()` so the main context isn't left half-changed, then rethrow.
  6. On success, call `context.rollback()` on the private context, so the copy isn't left with unsaved state.
- **Health:** `func resaveToHealth() async` now resaves the original: `await HealthSync.shared.resave(original)`, then
  `original.modelContext?.saveOrLog()`.
- `hasChanges` and `discard()` don't change. The private context is never saved, so `context.hasChanges` stays reliable.
- `init?` doesn't change. It still fetches the copy into the private context.

The rebuild gives every exercise and set a new identity. Nothing stores a set or exercise id persistently: records, widgets and
Health all use workout-level data. The live workout isn't affected, because a finished workout is never the live one.

`EditWorkoutView` Save, as round 1 item 4 asked:
- `do { try session.save(durationMinutes: minutes) }`.
- On success, `Task { await session.resaveToHealth() }` and then `dismiss()`.
- On failure, keep the sheet open, don't start the Health resave, and show
  `overlay.toast("Couldn't save your changes. Try again.", icon: "exclamationmark.triangle")`.

### A2. Keypad positions are read from the model when navigating

- **Position as a closure:** `KeypadController.Field` and `KeypadMeta` hold `let position: () -> [Int]` in place of `let order: [Int]`.
  `Field` gets a computed `var order: [Int] { position() }`, so `next()` and `completeSet()` compare current positions.
- **Building it:** `KeypadSlot.meta` builds the position from the live set, falling back to the captured values when the set is
  detached:
  `[set.exercise?.order ?? exerciseOrder, set.exercise?.orderedSets.firstIndex(of: set) ?? setIndex, column]`.
- **Why:** the active row can scroll off screen and unregister. A later reorder or removal then can't leave a stale position on
  the active field.

### A3. Fields re-register when their placeholder changes

`KeypadNumberField` also re-registers on `.onChange(of: placeholder)`. Fields register before `previous` has loaded. Without this,
Next focuses a cached field with a nil placeholder, which breaks the ± starting point, and with a stale `complete` closure. That
closure then fills empty values from no previous set at all.

### A4. One decimal separator for all keypad formatting

- **Instance formatter:** `KeypadController` gets `func format(_ value: Double) -> String`, which uses its own `decimalSeparator`
  through a new `EditableNumber.format(_ value: Double, separator: String)` overload. The locale-based `format(_:locale:)` calls
  that overload.
- **Where it's used:** `focus`, `step`, the panel's placeholder and ± labels, and the inactive `KeypadNumberField` text.

### A5. Test changes

- **Test 17** is replaced by `mainContextObjectsSeeTheSave`:
  1. Load the original graph in the main context, including set weights.
  2. In the session, rename the workout, change one set's weight to 120 and remove another set.
  3. `try session.save(durationMinutes: 30)`.
  4. With **no wait**, the same main-context `Workout` has the new name, `endedAt == startedAt + 1800` and one fewer set, and the
     remaining set's weight is 120.
  5. A fresh `ModelContext(container)` sees the same result.
  6. The session's private context has no changes.
- **Test 18b** (new): after the original is deleted in the main context and saved, `save` throws `EditError.workoutGone`.
- **Test 19** (new): stale keypad position.
  1. Use real models in an in-memory container: exercises A and B, two open sets each, with fields registered through
     `KeypadSlot.meta`.
  2. Focus A's set 1, then unregister it to simulate scrolling off screen.
  3. Swap A's and B's `order` values.
  4. `completeSet()` focuses A's set 2.
- **Test 5 extended:** focusing a field holding 62.5 shows text "62,5". Stepping it by 2.5 shows "65" and stores 65.
- **Test 6 split:** a separate check for each of `key`, `backspace` and `step`. Each one:
  1. Focuses a fresh live field with a non-nil value.
  2. Marks it dead.
  3. Calls only that operation.
  4. Asserts the value is unchanged and `active == nil`.

  Also assert that `next()` from a live field focuses the expected live field, `"c"`, and not a dead one.

## Amendments after review round 2 (supersede the sections above where they conflict)

### B1. Saving never discards other pending main-context work (blocker)

`target.rollback()` on failure also throws away a live workout's unsaved edits, because it shares the main context. In
`WorkoutEditSession.save`, right after the `workoutGone` guard and **before** touching `original`:

```swift
if target.hasChanges { try target.save() }   // flush other pending work first; on failure, throw with it intact
```

Leave this outside the do/catch, so its failure doesn't roll back. The later `target.rollback()` then only ever undoes this
session's changes.

### B2. The draft stays intact until the save succeeds

- **Don't** call `editor.removeUnfinished()` on the private copy.
- Copy the whole draft onto `original`, unticked sets and empty exercises included.
- Then run `WorkoutEditor(workout: original, context: target, isLive: false).removeUnfinished()` on the main-context graph,
  before `try target.save()`. That reuses the existing renumbering and superset normalising.
- If the save fails, the rollback restores `original`, and the draft still has everything the user entered.

### B3. Opening the editor surfaces a failed flush

`EditWorkoutView.onAppear`:
- Replace `context.saveOrLog()` with `do { try context.save() } catch { … }`.
- On failure, don't create the session. Show `overlay.toast("Couldn't open this workout. Try again.", icon: "exclamationmark.triangle")`
  and `dismiss()`.

### B4. The keypad's Complete set uses the current previous set

The placeholder alone doesn't capture the matched previous set. Fix it with a refresh key:

- Add `let refreshKey: String` to `KeypadMeta`.
- `KeypadSlot` gets a new stored `previousKey: String`. `ExerciseLogSection` builds it as `prev.map { "\($0.persistentModelID)" } ?? "none"`.
- `KeypadSlot.meta` sets `refreshKey = "\(previousKey)|\(column)"`.
- `KeypadNumberField` re-registers on `.onChange(of: meta.refreshKey)` and keeps `.onChange(of: placeholder)`.
- **Test 20:** `register` of an existing id swaps in the new `complete` closure. Register field "a" with a `complete` that records
  "old", focus it, register "a" again with one that records "new", then call `completeSet()`. Only "new" ran.

### B5. Handle a deleted original

- In `EditWorkoutView` Save, catch `WorkoutEditSession.EditError.workoutGone` separately. Show
  `overlay.toast("This workout was deleted.", icon: "trash")`, then `dismiss()`. Other errors keep the current retry toast and
  keep the sheet open.
- In `HistoryView`, the edit sheet's `onDismiss` must guard `!workout.isDeleted && workout.modelContext != nil` before
  recomputing records. `HistoryView.swift` is allowed for this.

### B6. The history trophy follows the record kind

`HistoryView.swift`, around line 179: the trophy currently goes on the set with the highest estimated 1RM whenever the exercise
has any record. Change it to:
- **Exercise has a `.heaviest`, `.oneRepMax` or `.setVolume` record:** keep today's rule, the highest estimated 1RM set.
- **Otherwise, it has a `.reps` record:** the first completed, non-warm-up set whose reps equal that record's value.
- **Otherwise, it has a `.hold` record:** the first completed, non-warm-up set whose seconds equal that record's value.

Put this in a small `static func trophySetIndex(records: [PersonalRecord], sets: [WorkoutSet]) -> Int?`. Pass it the entry's
`orderedSets` and match on the row index. **Test 21:** with an assisted `.reps` record of 10 and sets [40 kg × 8, 20 kg × 10],
the result is index 1. With a `.oneRepMax` record, it's the highest estimated 1RM set.

### B7. Cheaper keypad position (nit)

`KeypadSlot.meta`'s position closure:
- If `set.isAttached`, use `[exercise.order, set.order, column]`.
- Otherwise, use the captured `[exerciseOrder, setIndex, column]`.

`set.order` is kept contiguous by `WorkoutEditor` on every add, move and remove. Test 19 must still pass.

## Amendments after review round 3 (product owner asked to fix these; they supersede earlier text)

### C1. Complete set resolves the previous set when it runs

`ExerciseLogSection` captures `prev` while the row renders. The active field can be scrolled off screen and unregistered. If an
earlier set in the same exercise is then deleted, Complete set fills in values from the wrong previous set.

- **New helper:** add `static func currentPrevious(for set: WorkoutSet, in entry: WorkoutExercise, previous: [WorkoutSet]) -> WorkoutSet?`
  to `ExerciseLogSection`. It reads `let sets = entry.orderedSets`, finds `set`'s index (nil if it isn't there), and returns
  `matchingPrevious(for: index, in: sets, previous: previous)`.
- **Keypad path:** the `KeypadSlot` `complete` closure calls `toggle(set, Self.currentPrevious(for: set, in: entry, previous: previous), tracking: tracking)`.
  Don't use the captured `prev`.
- **Tick button:** use the same lookup in `SetRow`'s tick action, so both paths agree.
- **Rendering:** keep the render-time `prev` for showing the Previous column and for `previousKey`.
- **Test 22:**
  1. Make an entry with three open sets and a `previous` list of three sets with distinct weights.
  2. Remove the first set with `WorkoutEditor.remove(_:from:)`.
  3. `currentPrevious(for:)` on the original third set now returns the *second* previous set.

### C2. Error messages that close the editor are shown by the screen underneath

The "couldn't open" and "workout was deleted" toasts are posted to the edit sheet's own overlay, which closes straight away, so
the user never sees them.

- **`EditWorkoutView`:**
  - Add a nested `struct ExitMessage: Equatable { let text: String; let icon: String }` and a stored property
    `var onExit: (ExitMessage) -> Void = { _ in }`.
  - The two paths that close the sheet on an error call `onExit(...)` with the same text and icon, then `dismiss()`. They don't
    call `overlay.toast` themselves.
  - The retry toast for a failed save stays on the editor's overlay, because the sheet stays open.
- **`WorkoutDetailView` (`HistoryView.swift`):**
  - Add `@State private var exitMessage: EditWorkoutView.ExitMessage?`.
  - Pass `EditWorkoutView(workout: workout, onExit: { exitMessage = $0 })`.
  - At the **start** of the sheet's `onDismiss`, before the deleted-workout guard, run
    `if let m = exitMessage { exitMessage = nil; overlay.toast(m.text, icon: m.icon) }`.
  - Add `@Environment(\.overlay)` if the struct lacks it. `confirmDelete` already uses `overlay`, so it is probably there.
- This is view plumbing with no unit test. Say in your report how you checked it.

### C3. Trophies are decided per exercise entry

`newRecords` emits records per workout entry. The same exercise can appear twice in one workout, for example two assisted pull-up
entries reaching 9 and 12 reps over a previous best of 8, which gives two `.reps` records, 9 and 12. Today's lookup takes the
first record of a kind, so the second entry looks for 9.

Change `trophySetIndex` to `static func trophySetIndex(records: [PersonalRecord], sets: [WorkoutSet], tracking: Tracking) -> Int?`.
`records` are the records for this exercise id. The caller passes `info?.tracking ?? .weightReps`.

1. Compute `let mine = ExerciseRecords(sets: sets, tracking: tracking)`, which holds this entry's own bests.
2. Define `func hit(_ kind: PersonalRecord.Kind, _ value: Double?) -> Bool`. It is true when `value` isn't nil and some record of
   that `kind` has `abs(record.value - value) < 0.0001`.
3. Choose the set:
   - **Weight records:** if `hit(.heaviest, mine.heaviest)`, `hit(.oneRepMax, mine.bestOneRepMax)` or
     `hit(.setVolume, mine.bestSetVolume)`, return the first completed, non-warm-up set with the highest estimated 1RM. If no
     set has an estimated 1RM, return nil.
   - **Reps:** else if `hit(.reps, mine.mostReps.map(Double.init))`, return the first completed, non-warm-up set whose reps
     equal `mine.mostReps`.
   - **Hold:** else if `hit(.hold, mine.longestHold.map(Double.init))`, return the first completed, non-warm-up set whose seconds
     equal `mine.longestHold`.
   - Otherwise, return nil. An entry that didn't make the record gets no trophy, even if another entry of the same exercise did.

**Tests 23 and 24** replace and extend `TrophyTests`:

- **23, repeated exercise.** Records are `[.reps 9, .reps 12]` for `assisted-pull-up`, with `.assistedReps` tracking.
  - Entry 1, with sets [30 kg × 9, 30 kg × 7], gives index 0.
  - Entry 2, with sets [20 kg × 10, 20 kg × 12], gives index 1.
  - An entry with sets [30 kg × 8] gives nil.
- **24, weight records.**
  - A `.oneRepMax` record equal to the entry's best estimated 1RM gives the index of the highest-1RM set.
  - An entry whose bests match no record gives nil.
  - Also keep the existing assisted case: sets [40 kg × 8, 20 kg × 10] with a `.reps` record of 10 give index 1.

## Amendments after review round 4 (final pass; the product owner asked to fix these; supersede earlier text)

### D1. The keypad's ± starting point is looked up when it is used

C1 made Complete set look up the previous set at the moment it runs. The keypad placeholder is still captured when the field
registers. It's the number ± steps from and the grey number shown on the panel.

- **The placeholder becomes a lookup:**
  - `KeypadController.Field.placeholder` changes from `Double?` to `let placeholder: () -> Double?`.
  - `step(_:)` and `KeypadPanel` read `field.placeholder()` at the moment they run or draw.
- **`KeypadSlot` resolves the previous set:**
  - Add a stored closure `let currentPrevious: () -> WorkoutSet?`.
  - `ExerciseLogSection` passes `{ Self.currentPrevious(for: set, in: entry, previous: previous) }`.
- **`KeypadMeta` carries the lookup:**
  - Add `let placeholderValue: (() -> Double?)?`.
  - `KeypadSlot.meta(_:column:unit:step:)` gains a parameter `previousValue: @escaping (WorkoutSet) -> Double?`. It builds
    `placeholderValue: { currentPrevious().flatMap(previousValue) }`.
- **`SetFields` supplies the per-column conversion** that matches today's placeholder strings:
  - weight: `{ $0.weight.map(unit.fromKg) }`
  - reps: `{ $0.reps.map(Double.init) }`
  - seconds: `{ $0.seconds.map(Double.init) }`
  - distance: `{ $0.distance.map(unit.fromMetres) }`
  - minutes: `{ $0.seconds.map { Double($0) / 60 } }`
- **`KeypadNumberField.field`:** `placeholder: meta.placeholderValue ?? { EditableNumber.parse(placeholderString) }`, using the
  field's existing placeholder string. Its `accessibilityAdjustableAction` uses the same lookup.
- The placeholder *string* shown in the field keeps coming from the render-time `prev`, as it does today.
- **Test 25:**
  1. Make an entry with three open sets and previous weights of 50, 60 and 70 kg, with unit kg.
  2. Build the slot closure for the third set, delete the first set, and check the lookup returns 60.
  3. At the controller level: register a field whose `placeholder` closure reads a mutable box. Focus it, change the box, then
     call `step(1)`. The stepped value starts from the box's new value.

### D2. A repeated weighted exercise doesn't get a stray reps trophy

`newRecords` only checks reps and hold records when `heaviest == nil`. In `trophySetIndex`, after the weight-records branch and
before the reps and hold branches, add `guard mine.heaviest == nil else { return nil }`.

**Test 26:** with `.weightedReps` tracking and records `[.reps 10]`:
- entry sets [0 kg × 10] give index 0
- entry sets [10 kg × 10] give nil

### D3. Record rows get unique identities on the finish screen

`PersonalRecord.id` is "exerciseID-kind". Two records of the same kind for an exercise logged twice share it.
- `FinishWorkoutView.swift` line 136 or thereabouts: use `ForEach(Array(records.enumerated()), id: \.offset)`. This list is
  fixed-order. Change that line only; the rest of the file is the product owner's uncommitted design work.
- Grep `App/Sources` for any other `ForEach` over `[PersonalRecord]` keyed by `.id` or the default `Identifiable` id, and key those
  by offset too.
- Don't change `PersonalRecord` itself.

### Acceptance criteria changes

- **Criterion 5:** `EditWorkoutView.swift` contains no `autosaveEnabled` and no `rollback`. In `WorkoutEditSession.swift`, the
  private `context` is never passed to `save()`. Only `target.save()`, the main context, is.
- **Criterion 9:** the minimum test count rises to the new total (at least 48).

---

## Tests

Add a new file, `App/Tests/Batch1Tests.swift`. Use Swift Testing (`import Testing`, `@testable import Lift`) and the same style as
`LogicTests.swift`. For tests that need a database, use the in-memory container:

```swift
let container = try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
```

To build an `ExerciseInfo` in tests:

```swift
ExerciseInfo(custom: CustomExercise(name: "X", equipment: "barbell", muscle: "chest", tracking: .weightReps, animationID: nil), animation: nil)
```

Read `ExerciseInfo.init(custom:animation:)` first. If it needs more, adapt.

For a `Binding<Double?>` in keypad tests, store the value in a small `final class Box { var value: Double? }` and use
`Binding(get: { box.value }, set: { box.value = $0 })`.

All of these tests are required:

### Suite "Editable numbers"

1. `format`: these cases must all hold.
   - 62.5 gives "62,5" in `de_DE` and "62.5" in `en_US`.
   - 1250 gives "1250" in both. 1250.5 in `de_DE` gives "1250,5".
   - 100 gives "100". 0.3333 gives "0.33" in `en_US`.
   - With `Locale(identifier: "ar_SA")`, the result contains only ASCII digits and ".".
2. `parse`:
   - "62,5" and "62.5" give 62.5. " 62.5 " gives 62.5. ".5" gives 0.5. "5." gives 5. "1250" gives 1250.
   - "", "–", "1.2.3", "1,2.5", "abc", "-3" and "1e5" all give nil.
3. Round trip: for each of [0, 0.5, 2.25, 62.5, 100, 1250, 1250.75], `parse(format(x, locale: de_DE)) == x`, and the same for
   `en_US`.

### Suite "Rest countdown"

4. `countdownRange`:
   - A past date: `lowerBound == upperBound == date`.
   - A future date with an explicit `now`: `lowerBound == now`.

### Suite "Keypad"

5. German decimals: `KeypadController(decimalSeparator: ",")`. Register and focus one decimal field bound to a box, then key "6",
   "2", ".", "5". `text == "62,5"` and the box holds 62.5.
6. Dead field: register two fields. Focus the first, then make its `isAlive` return false. `key("5")` leaves the box untouched and
   `active == nil`. `completeSet()` and `next()` never focus a field whose `isAlive` is false.
7. Re-register: register a field at order [0,0,0] and focus it. Register the same id at order [1,0,0]. `active?.order == [1,0,0]`.

### Suite "Assisted records"

8. `ExerciseRecords(sets:tracking: .assistedReps)` on a completed 30 kg × 8 set: `heaviest`, `bestOneRepMax` and `bestSetVolume`
   are nil, and `mostReps == 8`. The same set with `.weightReps` still has `heaviest == 30`.
9. `newRecords` uses three finished workouts of `assisted-pull-up`, one day apart: 20 kg × 8, then 30 kg × 8, then 30 kg × 10. Use
   `tracking: { _ in .assistedReps }`.
   - Day 2 gives no records.
   - Day 3 gives exactly `[.reps]`.
   - `improvedExercises(in: [day2], ...)` is empty and `improvedExercises(in: [day3], ...)` is `["assisted-pull-up"]`.

### Suite "Replace exercise"

Every case uses a `Workout` inserted into an in-memory context and `WorkoutEditor(..., isLive: true/false)`.

10. **Live, with ticked sets.** Start with bench: 3 completed sets at 100 × 5, plus 1 open set at 100 × 5 with RPE 8. Replace it
    with a weight × reps exercise "fly".
    - There are now 2 entries, in order bench (index 0) then fly (index 1).
    - Bench has 3 completed sets with their values unchanged.
    - Fly has 1 open set, all of whose values are nil (RPE included).
    - Set orders are 0…n-1 in each entry, and both entries keep `restSeconds`.
11. **Live, with every set ticked.** Fly gets exactly one empty, open set.
12. **Live, nothing ticked.** There's still one entry, now with id "fly", and every value is cleared.
13. **Live, superset.** Start with [A(group 1) with 1 ticked set, B(group 1)] and replace A.
    - The order is [A, A′, B], all in group 1.
    - `isLastInSuperset(B)` is true, and `isLastInSuperset(A′)` is false.
14. **Not live, same tracking** (`previousTracking: .weightReps`, info `.weightReps`): the values are kept and the sets stay
    completed.
15. **Not live, different tracking** (`.weightReps` to a `.duration` info): the values are cleared and the sets stay completed.
    With `previousTracking: nil`, the values are cleared too.

### Suite "Edit session"

16. **Cancel survives another save.**
    1. Insert a finished workout ("Push", 2 completed sets) into `container.mainContext` and save.
    2. Open `WorkoutEditSession(editing:container:)`.
    3. Rename the copy to "Changed" and remove one set via `session.editor.remove(_:from:)`.
    4. Insert a `Routine(name: "Other")` into the main context and call `try mainContext.save()`.
    5. Call `session.discard()`.
    6. A fresh `ModelContext(container)` fetches the workout with name "Push" and 2 sets. The main-context object also has name
       "Push" and 2 sets.
17. **Save reaches the store.** Open a session, rename the copy, and call `session.save(durationMinutes: 30)`.
    - A fresh `ModelContext(container)` sees the new name, and `endedAt == startedAt + 1800`.
    - Fetch through `container.mainContext` with a `FetchDescriptor`. It must also see the new name. If this part fails, stop
      and report it. Don't work around it.
18. **Missing workout.** `WorkoutEditSession(editing:container:)` returns nil for a workout that was deleted and saved before.

---

## Order of work

1. Fix 1 (countdown).
2. Fix 2 (`EditableNumber` and its call sites).
3. Fix 6 (records, which changes signatures). Build, and fix every compile error at the callers.
4. Fix 5 (`isAttached` and the keypad).
5. Fix 4 (replace).
6. Fix 3 (`WorkoutEditSession` and the `EditWorkoutView` rewrite).
7. Write `App/Tests/Batch1Tests.swift` and update `LogicTests.swift`.
8. Run `xcodegen`, because there are new files, then the full build and tests. Fix anything that fails.

## Build and test commands

From the repo root:

```bash
cd App && xcodegen && xcodebuild test -project Lift.xcodeproj -scheme Lift \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' 2>&1 | tee /tmp/batch1-test.log | tail -60
grep -E "✘|error:|TEST (SUCCEEDED|FAILED)|Test run with" /tmp/batch1-test.log
```

```bash
cd StickKit && swift test 2>&1 | tail -3      # must still pass (untouched, sanity only)
```

At the baseline, the app run passed 27 tests in 8 suites (`** TEST SUCCEEDED **`), and the StickKit run passed 19 tests in 6
suites. The app build had four distinct pre-existing warnings: `UIScreen.main` deprecated in `Overlays.swift:308`, `Text +`
deprecated in `Components.swift:16`, a missing AccentColor, and a CFBundleVersion mismatch. Ignore the CoreData sandbox noise in
the log.

## Acceptance criteria

Each criterion must be checkable.

1. `grep -rn 'timerInterval: Date.now' App/Sources` prints nothing, and the six sites listed under Fix 1 use `countdownRange()`.
2. `grep -rn 'replacingOccurrences(of: ",", with: "")' App/Sources` prints nothing.
3. `grep -rn 'Double(.*replacingOccurrences' App/Sources` prints nothing.
4. `WeightUnit.format`, `number`, `formatEstimate` and `formatTotal` are byte-for-byte unchanged from the baseline:
   `git diff refs/spotter/batch1-base -- App/Sources/Models/Units.swift` only adds `EditableNumber`.
5. `EditWorkoutView.swift` contains no `autosaveEnabled` and no `context.rollback()`. Edits go through `WorkoutEditSession`.
6. `WorkoutEditor.replace` has the new signature, and its one caller passes `previousTracking`.
7. `ExerciseRecords` has no `init(sets:)` without `tracking:`. `newRecords` and `improvedExercises` take a `tracking` closure.
8. `KeypadController.Field` and `KeypadMeta` have `isAlive`. `key`, `backspace`, `step`, `next` and `completeSet` never write to,
   or focus, a field whose `isAlive()` is false. `KeypadNumberField` re-registers on order and title changes.
9. All 18 new tests exist under the names above and pass. All 27 existing app tests still pass. The total is at least 45 tests.
   The output shows `** TEST SUCCEEDED **`.
10. StickKit `swift test` passes, with 19 tests.
11. No new compiler warnings in any file this batch touches. Compare against the four baseline warnings above.
12. `git status --short` shows no files changed outside the list below, apart from the spec itself.
13. No `@Model` class gains, loses or renames a stored property: `git diff refs/spotter/batch1-base -- App/Sources/Models/Records.swift`
    only adds the `isAttached` extension.

## Files this batch may change

- `App/Sources/Models/WorkoutSession.swift`: the `Date.countdownRange` extension only
- `App/Sources/Models/Units.swift`: add `EditableNumber` only
- `App/Sources/Models/Records.swift`: add the `WorkoutSet.isAttached` extension only
- `App/Sources/Models/Stats.swift`: `ExerciseRecords`, `newRecords`, `improvedExercises`
- `App/Sources/Models/WorkoutEditor.swift`: `replace` and the `clearValues` helper
- `App/Sources/Models/WorkoutEditSession.swift`: **new**
- `App/Sources/Design/Keypad.swift`
- `App/Sources/Views/Workout/WorkoutLog.swift`
- `App/Sources/Views/Workout/Calculators.swift`: lines 92 and 224 only
- `App/Sources/Views/Workout/FinishWorkoutView.swift`: the `newRecords` call only
- `App/Sources/Views/RootView.swift`: line 119 only
- `App/Sources/Views/History/EditWorkoutView.swift`
- `App/Sources/Views/History/HistoryView.swift`: the `newRecords` calls only
- `App/Sources/Views/History/CalendarView.swift`: the two record call sites only
- `App/Sources/Views/Exercises/ExerciseDetailView.swift`: the two `ExerciseRecords` calls only
- `App/Tests/LogicTests.swift`: the `tracking:` arguments only
- `App/Tests/Batch1Tests.swift`: **new**

## Do not touch

- `StickKit/`, `Exercises/`, `App/Widgets/`, `App/Shared/`, `App/project.yml`, `App/Config/`, `App/DESIGN.md`, `App/AUDIT.md`, `README.md`
- `HealthSync.swift`, `CSVTransfer.swift`, `LiftIntents.swift`, `Body.swift`, `Catalog.swift`, `LiftApp.swift`
- The uncommitted design work, beyond the exact lines listed above. Keep the inline rest bar's look, the finish-screen celebration,
  the streak card and the stat-tile units as they are.
- Any `@Model` stored property, and `AppSchema.models`
- git state: no commit, stash, reset, checkout or branch

If something in this spec turns out to be wrong when you read the code (a line number has moved, an API doesn't exist, a test
can't be written as described), make the smallest change that meets the intent and **list it under "Deviations"** in your report.
Don't widen the scope.
