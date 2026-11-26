# Lift

A strength-training logger for iPhone, in the spirit of Hevy, where every exercise has a small rotatable 3D animation.
Animations aren't videos or models: each is a 1–3 KB `.stk` file of joint positions, drawn on the phone in real time
with Metal. The 67 bundled exercises take 175 KB together.

## Layout

| Folder | What's in it |
|---|---|
| `App/` | The iPhone app (SwiftUI + SwiftData, iOS 26.1+). `project.yml` generates the Xcode project. |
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

## App features

- **Workout**: start empty or from a routine; log sets with weight × reps (or reps / added weight / seconds,
  depending on the exercise); set types (warm-up, drop, failure); previous-session values in grey; tap ✓ to
  complete; per-exercise rest timer with a lock-screen notification; minimise to the bar above the tab bar.
- **Routines**: create, edit, duplicate; target sets per exercise; start in one tap.
- **History**: workouts by month, full detail, repeat a workout, save it as a routine.
- **Exercises**: 67 exercises with search and equipment/muscle filters; live 3D animation (drag to rotate,
  pinch to zoom, double-tap to reset, full screen, 0.25–1× speed); personal records, estimated-1RM chart,
  history and how-to steps.
- **Profile**: totals, week streak, 12-week volume / workouts / duration chart, sets per body part, kg/lb,
  default rest timer. Debug builds can add sample history from Settings.

Everything is stored on the device; there's no account or sync.
