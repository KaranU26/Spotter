# Lift

A strength-training logger for iPhone, in the spirit of Hevy, where every exercise has a small rotatable 3D animation.
Animations aren't videos or models: each is a 1–3 KB `.stk` file of joint positions, drawn on the phone in real time
with Metal. The 71 bundled exercises take 175 KB together (variants like weighted or assisted pull-ups share
their base exercise's file).

## Layout

| Folder | What's in it |
|---|---|
| `App/` | The iPhone app (SwiftUI + SwiftData, iOS 26.1+) and its Lock Screen widget extension (`Widgets/`). `project.yml` generates the Xcode project. |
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

Run the app's logic tests (next-weight suggestions, muscle recovery, plate and warm-up calculators):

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

Everything is stored on the device; there's no account or sync.
