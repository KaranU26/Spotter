# SwiftUI review: swiftui-pro skill (6 Dec 2026)

- **Scope:** `App/Sources`, `App/Widgets` and `App/Shared`, as they stand in the working tree, which
  includes the unfinished Batch 4.
- **Method:** a read-only check against all 11 of the skill's checklists, split across three reviewers. The
  high-severity findings were spot-checked in the code.
- **Platform:** iOS 26.1 target, iPhone only, Swift 6.0. No fix below needs iOS 27.

Severity: **H** = high (a bug, broken API or blocked user), **M** = medium, **L** = low.

## Status (6 Dec 2026)

The high-severity items 1–7 are fixed:
1. **Keypad redraws.** `KeypadController` now has `activeID`, `activeScrollID` and `isOpen`, which views observe and
   which change only when focus moves. Re-registered closures go to the unobserved `current` field.
2. **Set table clipping.** `SetTable` grows the column widths with the text size. From xxLarge up, Previous moves to
   its own line, and the header labels no longer wrap.
3. **Sheets that don't scroll.** `SheetCard` scrolls (`ViewThatFits`) only when the card is taller than the screen.
4. **Mixed navigation.** A `Route` enum and `routeDestinations()` are registered once at the root of the History and
   Profile stacks. Every link in those stacks is now a value link.
5. **Share on "/" in names.** `shareFileName` replaces "/" and ":", and failures show a toast.
6. **`Text +`.** `StatTile` uses `Text` interpolation instead.
7. **`UIScreen.main`.** `SheetScroll` uses the overlay host's measured height (`overlaySpace`).

Also fixed: time tiles in grid choice sheets stay on one line at large text sizes. The tests are in
`App/Tests/ReviewFixTests.swift`.

The medium and low items are still open.

## Top 12, in order

1. **H: Keypad changes redraw the whole logger.** `KeypadController.active` holds a struct of closures, which
   can't be compared, and it's reassigned on every focus, every Next and every re-registration. `activeID` is
   computed from it, so every `KeypadNumberField` and `ActiveWorkoutView.content` re-render, and with them
   every `SetRow`. Fix: store `activeID` separately, assign it only when it changes, and have the fields read
   only that. (`Keypad.swift:44–67`, `ActiveWorkoutView.swift:101`)
2. **H: The set table's fixed column widths clip scaled text.** The fields are 60, 50 and 70 pt wide, but the
   numbers grow to about 34 pt at large text sizes, so "102.5" is cut off and Previous shrinks to nothing.
   Fix: `@ScaledMetric` column widths, and a two-line row at accessibility sizes.
   (`WorkoutLog.swift:606–616, 855–875`)
3. **H: Custom sheets don't scroll.** `RestStage`, `DateSheet`, `ConfirmSheet` and `PromptSheet` render
   without `SheetScroll`, so Skip rest and Save can fall off a short screen at large text sizes.
   Fix: put `content` inside `SheetScroll` in `SheetCard`. (`Overlays.swift:185–193`)
4. **H: The History and Profile stacks mix navigation styles.** Closure `NavigationLink { CalendarView() }`
   sits alongside `navigationDestination(for:)`, and the History stack registers `Workout.self` twice (once in
   `CalendarView`). Fix: a `HistoryRoute` and a `ProfileRoute` enum pushed by value, registered once per stack.
   (`HistoryView.swift:52, 59`, `CalendarView.swift:149`, `ProfileView.swift:129, 147, 162, 241, 303`)
5. **H: Share fails silently on some workout names.** `appendingPathComponent("\(workout.name).png")` treats
   a "/" in the name as a missing folder, and the empty `catch {}` hides the failure. Fix: replace "/" in the
   name and show a toast on failure. (`FinishWorkoutView.swift:221–226`)
6. **H: `Text +` is deprecated on iOS 26.** It's used in `StatTile`. Fix: interpolate the styled texts with
   `Text("\(number)\(unit)")`. (`Components.swift:15–16`)
7. **H/M: `UIScreen.main` in `SheetScroll`.** It's deprecated, and the height is wrong on a folding iPhone.
   Fix: measure the host with `onGeometryChange`, or use `containerRelativeFrame`. (`Overlays.swift:308`)
8. **M: The rest bar and the date sheet's time row overflow narrow screens.** The rest bar needs about 336 pt
   but has 327 at 375 pt width, even at the default text size. The time row needs about 363 pt but has 354.
   Fix: `ViewThatFits`, with a compact fallback. (`WorkoutLog.swift:1126–1135, 1224–1238`, `Controls.swift:264–272`)
9. **M: Home does whole-history work in its body.** `Stats.streak(finished)` runs over every workout, and the
   hero reads live set state, so Home re-renders on every set tick under the logger. Fix: compute the streak in
   `.task(id:)` into `@State`, and move the active hero into its own view. (`WorkoutHomeView.swift:33–38, 84`)
10. **M: Hit targets under 44 pt.** `Chip`, `FilterMenu`, `SegmentedTabs` (36 pt), date cells (40 pt), the
    keypad's Complete set (40 pt) and the picker's info button (about 22 pt). Fix: `.minimumHitTarget()`.
11. **M: VoiceOver state is missing in several controls.**
    - Calendar and date cells read only "12".
    - `Chip` and the picker selection have no `.isSelected`.
    - Icon-only expand and close buttons have no label.
    - The speed control's label repeats on every segment.

    Fix: date labels and traits, `Button("Full screen", systemImage:)` with `.labelStyle(.iconOnly)`, and
    `.accessibilityElement(children: .contain)` on the speed control.
12. **M: Save failures are swallowed after user actions.** `saveOrLog` only prints, yet routine and measurement
    Save and "Save as routine" report success regardless. Fix: `do/try` with an error toast in those three places.

## By file

### WorkoutLog.swift
- **M:** `DispatchQueue.main.async` at line 1063 (rule: no GCD). Use `Task { … }`.
- **M:** `Binding(get:set:)` built for every field in every row (lines 852–880). Use labelled subscripts
  instead, e.g. `$set[weightIn: unit]`.
- **M:** Business logic inside `.task` (lines 76–83). Move it to `WorkoutEditor.loadHistory(for:)`.
- **M:** `ExerciseLogSection.body` runs 127 lines (179–306). Extract the header row, rest chip, set-kind button
  and ring into their own views.
- **L:** `.accessibilityInputLabels(["Rest timer"])` on the countdown button, whose label changes every second.
- **L:** A no-op `onChange` at lines 1212–1214. Delete it.
- **L:** A force unwrap at line 364.
- **L:** The file is 1,243 lines with about 20 types. Split it by screen.

### WorkoutHomeView.swift
- **M:** Whole-history work in the body (Top 12, item 9).
- **M:** `Binding(get:set:)` in the routine editor (lines 609–635).
- **L:** The 38×38 day cell clips scaled text (line 814).
- **L:** `showsIndicators: false` should be `.scrollIndicators(.hidden)`.
- **L:** The file is 822 lines. Split out the routine editor, reorder sheet, hero and week strip.

### HistoryView.swift / CalendarView.swift
- **H:** Navigation mixing (Top 12, item 4).
- **M:** `WorkoutDetailView` sorts `orderedSets` twice per row, re-runs records work per row, and keys rows by
  `\.offset` (lines 206–216).
- **M:** Calendar day cells have no date label or state, and are 40 pt tall. Empty days are enabled buttons that
  do nothing.
- **L:** The body regroups or refilters all history on every pass (HistoryView 9–10, CalendarView 107).
- **L:** The 44 pt column clips `.number(26)` (HistoryView 82).

### ProfileView.swift / MuscleMapView.swift / MeasurementsView.swift
- **H:** Navigation mixing (Top 12, item 4).
- **M:** MuscleMapView queries every workout to show eight days. Use a date predicate in `init`.
- **L:** `@State` properties that aren't private (MuscleMapView 134, MeasurementsView 436).
- **L:** A 28 pt unit label clips scaled text (MeasurementsView 356).
- **L:** The delete button should be `Button("Delete photo", systemImage: "trash", role: .destructive)`.

### ExerciseDetailView.swift
- **M:** `ExerciseRecords` is built twice per body (lines 283, 324). Compute it once.
- **M:** The history list is an eager `VStack` (line 378). Use `LazyVStack`.
- **M:** Icon-only expand and close buttons (lines 229, 132).
- **M:** The speed control's label repeats on every segment (line 238).
- **L:** `.padding(.bottom, 70)` doubles the safe-area inset.

### ExerciseLibraryView.swift / CustomExerciseEditor.swift
- **M:** The picker's info button is icon-only and about 22 pt, and the selection is visual only (lines 312–327).
- **M:** Search uses `contains`. Use `localizedStandardContains` so "developpe" matches "Développé".

### FinishWorkoutView.swift
- **H:** Share fails silently (Top 12, item 5).
- **L:** Filter the exercises before `ForEach` rather than inside it (lines 35–37).

### Overlays.swift
- **H:** Sheets don't scroll (Top 12, item 3).
- **H/M:** `UIScreen.main` (Top 12, item 7).
- **L:** The screen-changed `Task` runs in `onAppear` and is never cancelled. Use `.task`.
- **L:** The toast's `.padding(.top, 58)` guesses the navigation bar height.
- **L:** Use `ConcentricRectangle()` for the card that sits near the screen edge.

### Controls.swift / DesignSystem.swift / Components.swift / Keypad.swift
- **H:** `Text +` in `StatTile` (Top 12, item 6).
- **M:** Hit targets under 44 pt: `Chip`, `FilterMenu`, `SegmentedTabs`, date cells and Complete set.
- **M:** The time row overflows (Top 12, item 8).
- **M:** C-style `%02d` formatting, and the time picker is always 24-hour. Use `.formatted(.number.precision(…))`
  and `Duration.formatted(.time(pattern:))`.
- **L:** `LiftToggleStyle` has no `.isToggle` trait.

### RootView.swift / LiftApp.swift
- **M:** `let _ = updateTypeScale()` mutates global state and `UIAppearance` during body, and
  `.id(dynamicTypeSize)` resets navigation. Longer term, a `ScaledFont` modifier built on `@ScaledMetric`
  would avoid both.
- **M:** The new `DatabaseRecoveryView` (Batch 4) sits outside `RootView`, so it never gets the `TypeScale`
  update. Move the update up to the `WindowGroup`.

### Records.swift
- **M:** `saveOrLog` swallows errors after user Save actions (Top 12, item 12).

### Widgets/ProgressWidgets.swift
- **L:** `.system(size: 34)` and `.system(size: 8)` don't scale. Use text styles.
- **L:** `WeekDots` has no labels.

## Localization (M, groundwork)

There's no String Catalog, and the design layer passes plain `String` (`StatTile`, `RowGroup`, `ValueRow`,
`MenuItem`, `Choice`, toasts), so `Text(String)` shows text verbatim and nothing could be translated.
- **Plurals are built by hand in 19 places.** `CalendarView.swift:284, 398` already show "1 sets" in English.
- **Units and numbers are hand-built.** `Units.swift` builds "\(n) kg", "1h 2m" and "%d:%02d", and the
  percentages are built by hand. `StatTile.split` re-parses formatted strings.
- **Lists are joined with " and "** (`ExerciseDetailView.swift:278`).
- **`Calendar.current` is used in views.** Use `@Environment(\.calendar)` instead.

Fix in order:
1. Make the components take `LocalizedStringResource`.
2. Replace hand-built plurals with `^[\(n) set](inflect: true)` or catalog plural variants.
3. Use `Measurement`, `.percent` and `.list` formatting for units, percentages and lists.

## Low-priority modernisation (batch these together)
- Use the closure form `.overlay { … }` instead of `.overlay(shape)` (about 20 places).
- Write `ForEach(x.enumerated(), id: \.element.id)` without the `Array(…)` wrapper.
- Use `count(where:)` instead of `filter{}.count`.
- Use `appending(path:)` and `replacing` instead of `appendingPathComponent` and `replacingOccurrences`.
- Remove redundant `import UIKit` lines.
- Prefer `@concurrent` functions to `Task.detached`.
- Use `sensoryFeedback` for simple haptics.
- Move custom bottom bars from `safeAreaInset` to `safeAreaBar()`.
- Toolbar items should be `Button(title, systemImage:)`.
- `EditWorkoutView`'s keypad transition never plays, because the view it's attached to is always present.

## What's already good
- No deprecated basics: no `foregroundColor`, `cornerRadius()`, `NavigationView`, `tabItem` or
  `PreviewProvider`.
- Earlier audit fixes hold:
  - modal VoiceOver sheets and the toast
  - 44 pt targets on the tick, ellipsis and rest chip
  - Dynamic Type through `TypeScale`
  - Reduce Motion through `Motion.response`
- Lists of thumbnails use cached still images inside lazy stacks.
