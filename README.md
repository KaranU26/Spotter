# Spotter

The app is called Spotter. The Xcode project, targets and Swift types still use the working name `Lift`.
The app icon is a layered Icon Composer file (`App/Sources/AppIcon.icon`); `App/Icon/make-icon.py` regenerates it.

A strength-training logger for iPhone, in the spirit of Hevy, where every exercise has a small rotatable 3D animation.
Animations aren't videos or models: each is a 0.1–1.3 KB `.stk` file of joint positions (30 frames a second,
delta-coded and compressed), drawn on the phone in real time with Metal at up to 120 fps. The 71 bundled exercises
take 53 KB together (variants like weighted or assisted pull-ups share their base exercise's file).

## Layout

| Folder | What's in it |
|---|---|
| `App/` | The iPhone app (SwiftUI + SwiftData, iOS 26.1+) and its widget extension (`Widgets/`: Live Activity, Home and Lock Screen widgets). `Shared/` is compiled into both. `project.yml` generates the Xcode project, Info.plist and entitlements. |
| `App/DESIGN.md` | The visual system ("Plate & Chalk"): colour tokens, type, layout, motion, and why. Tokens live in `App/Sources/Design/DesignSystem.swift`. |
| `StickKit/` | Swift package: the Metal renderer, `.stk` format and player, `StickView` (ships in the app), plus Mac-only authoring tools. |
| `Exercises/Definitions/` | One JSON5 file per exercise: key poses, timing, equipment, muscles, how-to. **Edit these.** |
| `Exercises/Baked/` | Generated `.stk` files + `catalog.json`, bundled into the app. Don't edit by hand. |
| `Exercises/README.md` | How to write an exercise definition. |

## Common tasks

Open the app in Xcode (regenerate the project after adding or removing source files):

```bash
cd App && xcodegen && open Lift.xcodeproj
```

Add or change an exercise: edit `Exercises/Definitions/<id>.json5`, watching it in the live preview, then bake:

```bash
cd StickKit && swift run StickPreview
```

```bash
cd StickKit && swift run stick-bake
```

Check every exercise at a glance (writes `snapshots/contact-sheet.png`):

```bash
cd StickKit && swift run stick-snapshot
```

Run the tests (format, IK, and per-exercise checks for reach, floor contact, size and smooth playback):

```bash
cd StickKit && swift test
```

Run the app's logic tests (next-weight suggestions, muscle recovery, plate and warm-up calculators, CSV import/export
and exercise-name matching):

```bash
cd App && xcodebuild test -project Lift.xcodeproj -scheme Lift -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max'
```

## App features

- **Workout**: start empty or from a routine; log sets as weight × reps, bodyweight reps, added weight
  (weighted pull-ups), assistance (assisted machines), a timed hold, or distance + time; set types (warm-up,
  drop, failure); optional RPE column; previous-session values in grey; tap ✓ to complete; minimise to the bar
  above the tab bar.
- **Supersets and circuits**: link any exercises from the ⋯ menu; they're colour-tagged and the rest timer only
  runs after the last one in the group.
- **Rest timer**: per exercise, ±15 s, with a notification and a Lock Screen / Dynamic Island countdown that
  shows the next exercise.
- **Calculators**: plate calculator (per-side plates in standard colours, any bar) and warm-up sets
  (empty bar, 40/60/80 %, rounded to loadable plates), seeded from your planned or last weight.
- **Reorder** exercises (drag) and sets; replace an exercise mid-workout.
- **Routines**: folders, drag to reorder, move between folders, duplicate; target sets and supersets per routine.
- **History**: workouts by month; **edit a finished workout** (sets, date, duration, notes; Cancel rolls back);
  repeat it or save it as a routine.
- **Exercises**: 71 built in plus your own **custom exercises**, which can borrow any built-in animation;
  search and equipment/muscle filters; live 3D animation (drag to rotate, pinch to zoom, double-tap to reset,
  full screen, 0.25–1× speed); personal records, estimated-1RM chart, history and how-to steps.
- **Next-weight suggestions**: under each exercise in the logger, a plain rule from last session
  ("You hit 92.5 kg × 6 on every set at about RPE 7.5. Add 2.5 kg.") with one-tap Apply. Holds the weight when
  reps dropped or the last session was near max effort.
- **Progress charts** per exercise: est. 1RM, heaviest weight, best set, session volume or reps over 1M / 3M / 1Y / All,
  with tap-to-inspect.
- **Muscle map**: front and back body diagram shaded by working sets this week (secondary muscles count half),
  plus a recovery view estimated from how recently and how hard each muscle was trained.
- **Body**: body weight, body fat and 11 tape measurements with trend charts; progress photos (stored on device,
  dated from the photo) with a first-vs-latest comparison. The latest weigh-in feeds bodyweight-exercise volume.
- **Calendar and recaps**: month calendar of training days, monthly recap (totals, PRs, focus, vs last month,
  most-trained exercises) and a yearly recap.
- **Profile**: totals, week streak, 12-week volume / workouts / duration chart, muscle map, links to Body,
  Calendar, Recap and Settings. Settings: kg/lb, default rest, RPE on/off, bar weight. Debug builds can add sample history.
- **Widgets**: Home Screen (small: week streak and this week's days; medium: adds last workout and a Start button for
  the routine you're due) and Lock Screen (circular weekly goal, rectangular, inline). They read a small JSON snapshot
  the app writes to the shared App Group whenever data changes.
- **Apple Health** (Settings, off by default): saves finished workouts as Traditional Strength Training, including
  edits and deletions; offers to add past workouts when first turned on; saves weigh-ins logged in Spotter and imports
  body weight from scales and other apps.
- **Siri and Shortcuts**: "Start a workout in Spotter", "Start Push Day in Spotter", "Log my weight in Spotter",
  "How's my training week in Spotter". Routines show up as Shortcuts parameters.
- **Import and export** (Settings › Your data): export every set as CSV in Hevy's column layout; import CSV
  exports from Strong (kg or lb, comma or semicolon files) or Hevy. The preview matches exercise names to the
  library, lets you fix matches, creates custom exercises for the rest and skips workouts already in Spotter.
- **Deep links**: `lift://open`, `lift://start` and `lift://start?routine=<id>` (used by the widgets).

Everything is stored on the device; there's no account or cloud sync. An Apple Watch app and iCloud sync are
planned but not built.

### Running on a real iPhone

The bundle IDs are `com.kubhi.spotter` (plus `.widgets` and `.tests`) and the App Group is
`group.com.kubhi.spotter`, signed with team `343VM49F7W`. The team is `DEVELOPMENT_TEAM` in `App/project.yml`: set
it there, not in Xcode's Signing tab, because `xcodegen` rewrites the project. To run on a phone: sign in to the
developer account in Xcode → Settings → Accounts, connect the iPhone (iOS 26.1 or later), turn on Settings → Privacy
& Security → Developer Mode, then `cd App && xcodegen && open Lift.xcodeproj`, pick the phone and Run. If you change
the bundle IDs, change the App Group in `App/project.yml` and `WidgetSnapshot.appGroup` to match.

Xcode Cloud: the project isn't committed, so `App/ci_scripts/ci_post_clone.sh` installs XcodeGen and generates
`App/Lift.xcodeproj` after each clone. Xcode Cloud sets the build number itself.
