# Spotter UI audit — 27 Nov 2026

**Status:**
- **Fixed:** C1–C4, H1–H4, H6–H8 and H13 (27 Nov 2026).
- **Fixed (4 Dec 2026, batch 4):** H9 (every 3D demo has play/pause and starts paused with Reduce Motion), H10
  (the photo viewer is forced dark), M1 (the app follows the system appearance by default) and M13 (the Reduce Motion gaps).
- **Follow-ups from batch 4:** the remaining text-contrast failures (`signalText` and `positiveText` darkened in
  light mode; the orange and gold text in Calculators and the import list moved to `signalText`; widget weekday
  labels raised to 0.6) and the hit-target gaps (rest bar, back and ellipsis buttons, set-kind badge, expand
  button, compact segmented control) are done. The swipe-action tint in `DataTransferViews.swift` and the text-field
  height in `SystemNumberField` are left as they were.
- **Partly fixed:** M7 (the tick is now a toggle). M10 is still open.
- **Still open:** everything else below.

Scope: the iOS app (`App/Sources`, `App/Widgets`). Method:
- code review of accessibility, theming, performance and layout
- contrast computed from the Theme tokens
- the home, exercises and profile screens checked on the iPhone 17 Pro Max Simulator.

Every finding was checked in the code or on screen. Nothing has been fixed yet. The suggested
`/command` for each issue is the skill that fixes that kind of problem.

## Anti-patterns verdict: pass, with three tells

The app doesn't read as AI-generated. It has a clear point of view:
- one ink-and-chalk palette with a single signal colour
- an expanded display face used consistently
- the 3D athlete as the hero, not decoration
- radii mostly follow the hierarchy.

Three patterns from the generic default remain:
1. **The Profile header is the "hero metric" template.** A giant orange "7" is followed by a row of three big
   numbers with small labels (24 Workouts / 142,718 kg Lifted / 21h 1m Time). It's the most templated screen
   in the app. (`ProfileView.swift:20-41`) → `/distill`, `/arrange`
2. **The widget and share card use template chrome.** The widget has an all-caps "LAST" eyebrow and middle-dot
   meta strings ("17 hours ago · 2 sets", "7-week streak · 5 this week"). The share card has a tracked
   all-caps "LIFT" wordmark. (`ProgressWidgets.swift:114,116,194,200`, `FinishWorkoutView.swift:263`) →
   `/clarify`
3. **Most surfaces are the same grey rounded card.** On Home and Profile nearly everything sits in a
   `Theme.iron` card. About 30 literal corner radii (34, 22, 18, 16, 14, 10, 9, 8) bypass `Theme.Radius`, so
   the hierarchy is drifting. → `/normalize`

## Executive summary

| Severity | Count |
|---|---|
| Critical | 4 |
| High | 13 |
| Medium | 14 |
| Low | 9 |

The five issues that matter most:
1. **No text in the app scales with Dynamic Type.** `Font.display`/`Font.number` and 139 `.system(size:)` calls use
   fixed sizes. Users who set large text get nothing.
2. **VoiceOver can't log a workout properly.** Custom sheets aren't modal, the keypad isn't reachable, and set rows
   read "Complete set" with no context.
3. **The light theme fails contrast.** Grey secondary text (`ash`) is 3.3–3.6:1 and orange text is 3.4–3.7:1,
   on about 90 texts.
4. **The History recap runs one database fetch per exercise for every workout, inside the view body.** With a
   year of data, the app stalls for seconds whenever the month changes.
5. **The rename leaked.** The workout share card, the thing users post, still says "LIFT", and the widget
   gallery still shows "Lift".

**Score: 6.5 / 10.** The visual design is strong and Reduce Motion is handled better than in most apps.
Accessibility for large text and VoiceOver, light-mode contrast, and two performance hot spots pull it down.

## Critical

**C1. Dynamic Type isn't supported anywhere in the custom type** (accessibility, WCAG 1.4.4)
- **Where:** `DesignSystem.swift:116-123` (`display`/`number` wrap `.system(size:)`), 139 direct `.system(size:)`
  calls (for example `Keypad.swift:142`, `WorkoutLog.swift:183`, `Controls.swift:24`), and nav-bar fonts fixed at
  `DesignSystem.swift:130-131`.
- **Impact:** low-vision users see the logger, keypad, sheets and home screen at fixed sizes.
- **Fix:** make the helpers take a `Font.TextStyle` (`.system(style, weight:).width(.expanded)`), or scale with
  `@ScaledMetric(relativeTo:)`, and scale the nav fonts with `UIFontMetrics`. Then fix the fixed heights that
  will clip: `Controls.swift:27,106`, `WorkoutLog.swift:847,894`, `Overlays.swift:587`.
- **Command:** `/adapt`, `/typeset`

**C2. Custom sheets and confirmations aren't modal for VoiceOver** (accessibility, WCAG 1.3.2 / 2.4.3)
- **Where:** `Overlays.swift:139-155, 170-202`. There's no `.isModal`, the content behind isn't hidden, focus
  doesn't move, and nothing is announced.
- **Impact:** a VoiceOver user doesn't know that "Discard workout?", the set-kind, RPE or rest pickers opened,
  and can swipe into the page behind them.
- **Fix:** add `.accessibilityAddTraits(.isModal)` on `SheetCard`, `.accessibilityHidden(center.sheet != nil)` on
  the content behind it, and move focus to the sheet title with `AccessibilityFocusState`.
- **Command:** `/harden`

**C3. Weight and reps can't be entered with VoiceOver** (accessibility)
- **Where:** `KeypadNumberField` is a Button (`WorkoutLog.swift:837-857`). `focus()` only shows the panel
  (`Keypad.swift:49-57`, `ActiveWorkoutView.swift:99-103`).
- **Impact:** this is the app's core task. Focus never reaches the keypad, the field has no adjustable action, and
  braille or typed input is impossible.
- **Fix:** while VoiceOver is running, fall back to the system number field (`SystemNumberField` already
  exists). Otherwise add `.accessibilityAdjustableAction` stepping by `meta.step`, and move focus to the keypad.
- **Command:** `/harden`

**C4. The History recap fetches inside the view body** (performance)
- **Where:**
  - `CalendarView.swift:19-37`: `Recap.init` calls `Stats.newRecords` for every workout, and each call runs a
    SwiftData fetch per exercise (`Stats.swift:53-74`).
  - It's built in the body at lines 189 and 246; line 286 flat-maps every set per row.
- **Impact:** the main thread stalls for seconds with a year of history, on every month change and every
  re-render.
- **Fix:** compute it in `.task(id: month)` on a `ModelActor`, find all bests in one date-sorted pass, and cache
  the result.
- **Command:** `/optimize`

## High

| # | Issue | Where | Impact | Fix | Command |
|---|---|---|---|---|---|
| H1 | Light `Theme.ash` text fails contrast: **3.62** on white, **3.26** on iron, **2.91** on steel | about 89 uses, for example `Components.swift:24`, `Controls.swift:25,162`, `WorkoutHomeView.swift:108` | Secondary text (labels, subtitles, previous sets) is hard to read in daylight at the gym. WCAG 1.4.3 | Light value `0x6C6C72` (5.2 / 4.7 / 4.2) or `0x636366` (6.0 / 5.4 / 4.8) | `/colorize` |
| H2 | Orange `signal` used as small text: **3.72** on white, **3.35** on iron | `WorkoutHomeView.swift:104-106` ("Up next, last done yesterday"), `FinishWorkoutView.swift:100-102`, `Components.swift:119`, `WorkoutLog.swift:184,1040` | Key status lines fail AA | Add a `signalText` token (light `0xC93A0A`, 5.1 / 4.6); keep `0xEE4B14` for fills | `/colorize` |
| H3 | Plate colours used as text: yellow **1.64**, green **2.35** on iron | `WorkoutLog.swift:458-461` (superset tags), green "+%" at `CalendarView.swift:213`, `ExerciseProgressChart.swift:148`, `MeasurementsView.swift:233` | Superset letters and progress deltas are nearly invisible in light mode | Keep a coloured dot; set the text in `chalk` | `/colorize` |
| H4 | **The share card still says "LIFT"** | `FinishWorkoutView.swift:263` | The image users post on social media has the old name | Use "Spotter" and the new icon mark, in sentence case | `/clarify` |
| H5 | The plate hides the athlete's head in the Home hero | Back-squat camera (catalog `cameraYaw`) as used by `WorkoutHomeView`'s stage | The first image on the main screen shows a plate where the face should be | Give the Home hero its own camera: three-quarter from behind, or the side view the routine thumbnail uses | `/polish` |
| H6 | Touch targets under 44 pt in the logger | Set kind 30×34 (`WorkoutLog.swift:675`), tick 40×34 (700), RPE 40×34 (782), number fields 34 tall (847), ellipsis 34×34 (305), rest chip and Apply ~28 tall (226, 410), Skip and ±15 at 40 (988, 1086); also `Controls.swift:97` (22×22), `CalendarView.swift:114,122`, `WorkoutHomeView.swift:809` (32×32) | Mis-taps mid-set, with sweaty hands, on the screen used most | Keep the visuals; grow the hit area with `.contentShape` and padding, or `frame(minHeight: 44)` | `/adapt` |
| H7 | Set rows give VoiceOver no context | Tick "Complete set" with no set number and no toggle trait (`WorkoutLog.swift:705`); fields read "kg, 60" (857); "Copy previous set" overrides the record badge (644 vs 625) | VoiceOver users can't tell which set they're on, and never hear about personal records | Label "Set 2, 60 kg × 8, done"; give the tick `.isToggle`; add "personal record" | `/harden` |
| H8 | The undo toast auto-dismisses and isn't announced | `Overlays.swift:105-109` (2.4 s / 4.5 s); used for "Set deleted" and "Removed exercise" | A VoiceOver user can't undo in time. WCAG 2.2.1 | Post an announcement; don't time out while VoiceOver or Switch Control is running; add a named Undo action | `/harden` |
| H9 | The 3D demo keeps looping with Reduce Motion on, and there's no pause | `ExerciseVisuals.swift:121` (only the idle spin is turned off); autoplays on the Home hero, the summary and the rest stage | Vestibular trigger, and no way to stop the animation. WCAG 2.2.2 | With Reduce Motion, show the still thumbnail with a play button; add pause on tap | `/animate`, `/harden` |
| H10 | The photo viewer ignores the appearance mode | `MeasurementsView.swift:428,470` (black page with near-black chalk title in light mode), 465 (`.secondary` captions), 393-396 | Titles and captions in progress photos are invisible in light mode | `.environment(\.colorScheme, .dark)` on the viewer | `/normalize` |
| H11 | Image caches have no limit and render on the main thread | `ThumbnailCache` (`ExerciseVisuals.swift:8-28`, about 77 MB per scheme at @3x); `AnatomyRenderer` cache key includes the GeometryReader size (`MusclesWorked.swift:180-217`) | Memory grows and can trigger a jetsam kill; the first scroll through the library stutters | `NSCache` with a cost limit, purged on memory warning; render asynchronously behind a placeholder; round sizes to fixed steps | `/optimize` |
| H12 | Profile totals are recomputed in the body over all workouts and sets | `ProfileView.swift:21, 39-40` | Lag on every metric toggle and save, growing with history | Cache the totals, invalidating on save | `/optimize` |
| H13 | "Rest over" is a haptic only while the app is open | `WorkoutSession.swift:180-185` (no `willPresent`, no announcement) | Deaf and blind users, or a phone on the bench, miss the end of rest | Announce it, and show a banner using `UNUserNotificationCenterDelegate.willPresent` | `/harden` |

## Medium

- **M1. The app ignores system dark mode by default.** `@AppStorage` defaults to `.light` (`LiftApp.swift:30`),
  so users who run dark mode get a bright app at night. Default to `.system`. → `/normalize`
- **M2. The primary action is below the fold.** On the largest iPhone, Home's "Start Legs" sits under the tab bar
  until you scroll, and on smaller phones it's further down. The weekly-goal card and the week strip take the
  first screen. → `/arrange`
- **M3. The Profile stat row is cramped.** `minimumScaleFactor(0.6)` (`Components.swift:17`) shrinks "142,718 kg",
  so the three baselines don't line up, and "21h 1m" touches the edge. At 375 pt it truncates. → `/arrange`
- **M4. The widget looks like a different app.** It's always dark with the yellow accent (`ProgressWidgets.swift:54`,
  `LiftWidgets.swift:15`), while the app defaults to light with orange. The weekday labels are white at 45 %
  opacity (4.47:1). → `/normalize`
- **M5. Small-screen overflow.**
  - `DateSheet` time row (`Controls.swift:257-265`): needs about 339 pt, has 327 at 375 pt width.
  - `RestTimerBar` (`WorkoutLog.swift:963-997`): overflows at 320 pt.
  - Set-row columns: leave about 4 pt for "Previous" at 320 pt with RPE on.
  → `/adapt`
- **M6. No `.isHeader` traits.** `SectionHeading` (`DesignSystem.swift:241`), `SheetHeader` (`Overlays.swift:256`), the
  exercise name (`ExerciseDetailView.swift:146`). → `/harden`
- **M7. Stat tiles and date grids aren't combined for VoiceOver.**
  - Each stat's value and title read separately (`Components.swift:12-25`). The finish count-up reads "0" first.
  - Selected, today and trained days are shown by colour or dot only (`Controls.swift:323-338`,
    `CalendarView.swift:154-172`), and `Chip` has no `.isSelected` (`DesignSystem.swift:256-274`).
  → `/harden`
- **M8. The progress chart reads each value three times** (area, line and point marks), and it has no chart
  descriptor (`ExerciseProgressChart.swift:111-128`). → `/harden`
- **M9. Exercise detail controls aren't labelled.** The expand button is icon-only (`ExerciseDetailView.swift:121-125`),
  "Drag to rotate" has no alternative, and the speed control's label probably applies to every segment (133).
  → `/harden`
- **M10. The exercise picker's selection is visual only.** It's a numbered badge with no `.isSelected`, and the
  `info.circle` button has no label and is tiny (`ExerciseLibraryView.swift:292-323`). → `/harden`
- **M11. Several live 3D views can run at once and never pause.** `StickMTKView` runs at 60 fps with 4× MSAA, even
  off-screen or at speed 0. The logger can open one per exercise (`WorkoutLog.swift:196-203`). This drains the
  battery during a workout. → `/optimize`
- **M12. Observation churn in the catalog.** `animation(for:)` writes to an `@Observable` dictionary during
  bodies (`Catalog.swift:180-186`), which invalidates every reader. → `/optimize`
- **M13. Reduce Motion gaps.**
  - Submenu slide: `Overlays.swift:370`.
  - Record badge spring: `WorkoutLog.swift:631,641`.
  - Tick spring: line 702.
  - Muscle text slide: `MusclesWorked.swift:40`.
  - Month change: `CalendarView.swift:130`.
  → `/animate`
- **M14. Smaller performance costs.**
  - Full-size photos are decoded in the body (`MeasurementsView.swift:418,456`).
  - `FinishWorkoutView.swift:91` loads every workout just to count them.
  - The rest ring's `TimelineView` redraws 30 times a second (`WorkoutLog.swift:1004`).
  → `/optimize`

## Low

- **L1. The cable crossover thumbnail is cropped.** Since the towers moved, the right tower runs off the tile and
  the figure is small. Retune its catalog camera. → `/polish`
- **L2. "5 of 3" reads oddly once the goal is passed.** Prefer "5 done, goal 3" or "Goal done, 5 workouts". → `/clarify`
- **L3. Muscle volume numbers have no unit.** "Hamstrings 15.5" on Profile: say "15.5 sets". → `/clarify`
- **L4. Alias tokens are mixed in.** `accent`, `gold`, `card` and `background` appear alongside `signal`, `iron`
  and `ink` (`CalendarView.swift:80,94,162-169,272`, `HistoryView.swift:181`, `Calculators.swift:237`,
  `MuscleMapView.swift:187`). Delete the aliases. → `/normalize`
- **L5. Colours bypass the theme.**
  - The streak badge hard-codes hex and is white on yellow in dark mode, 1.56:1 (`WorkoutHomeView.swift:709-711`).
  - There are `.orange` literals (`Calculators.swift:122`, `DataTransferViews.swift:202,211`).
  - `AnatomyRenderer` hard-codes RGB (`MusclesWorked.swift:192,195`).
  → `/normalize`
- **L6. System styles are mixed with the design system.** About 40 uses of `.secondary`, `.tertiary`,
  `.headline` and `.largeTitle` in Calendar, MuscleMap and the Profile hub; the routine editor uses
  `.bordered`/`.borderedProminent` (`WorkoutHomeView.swift:479-491`). → `/normalize`
- **L7. Duplicate components.**
  - `WeekStrip` and `TagLabel` are unused; `WeekDateStrip` reimplements the week strip.
  - The `CalendarView` grid duplicates `DateSheet`'s.
  - The Profile hub hand-rolls `RowGroup`.
  - The Skip pill and `RestStepButton` duplicate shared controls.
  → `/extract`
- **L8. Small accessibility gaps.** Decorative icons aren't hidden (`Overlays.swift:212,540`). `LiftToggleStyle`
  has no `.isToggle`. Some `lineLimit(1)` text has no scale factor (`Controls.swift:162`,
  `WorkoutHomeView.swift:333`, `HistoryView.swift:88`, `RootView.swift:96`). → `/harden`
- **L9. Widget week dots have no labels.** Trained days are shown by fill only (`ProgressWidgets.swift:146-160`). → `/harden`

## Systemic patterns

- **Fixed type sizes everywhere** (C1). One change to the two font helpers fixes most of it; the rest is a
  mechanical sweep of `.system(size:)`.
- **Light mode was tuned by eye, not measured.** `ash` and `signal` pass in dark mode and fail in light mode
  (H1–H3). One token change fixes about 100 texts.
- **Custom controls skip the accessibility work native controls get for free.** Sheets, keypad, toast, chips and
  date cells all need traits, labels and focus handling (C2, C3, H7, H8, M6–M10).
- **Expensive work in view bodies.** Recap, profile totals, photo decoding and catalog loads (C4, H11, H12, M12, M14).
- **Token drift.** Roughly 30 literal radii, alias colour tokens, and system styles mixed in (L4–L6).

## What's working well

- **Reduce Motion is a first-class setting.** The shared `Motion.response` turns overlay, keypad and rest
  transitions into fades, and stops the idle spin, LiveDot pulse and count-up.
- **The visual identity is distinctive.** Chalk and ink, one signal colour, expanded display type, and a live 3D
  athlete instead of stock photos. It doesn't look like its competitors.
- **Composite visuals have good VoiceOver summaries.** The anatomy pair, the weekly-goal ring with a hint, and
  the week strips; the decorative rest ring is hidden.
- **List performance is sound.** Thumbnails are cached static Metal snapshots, not live views, inside
  `LazyVStack`/`LazyVGrid`; logger data loads in `.task(id:)`; toast and rest tasks are cancelled properly.
- **Dark mode contrast is strong.** Everything passes except `ash` on `steel` (4.37).

## Recommended order

1. **Now (blockers):** C1 Dynamic Type, C2 and C3 VoiceOver in the logger, C4 recap performance, H4 the "LIFT"
   share card.
2. **This sprint:** the H1–H3 contrast tokens (one change each), H5 hero camera, H6 touch targets, H7–H9 and H13
   accessibility, H11–H12 performance.
3. **Next sprint:** M1 default to system appearance, M2 move Start above the fold, M3 stat row, M4 widget, M5
   small screens, the remaining VoiceOver traits, M11 pausing 3D views.
4. **Later:** the Profile hero-metric rethink, the token clean-up (L4–L7), Low items.

## Commands to fix this

| Command | What it fixes |
|---|---|
| `/harden` | VoiceOver and resilience: C2, C3, H7, H8, H13, M6–M10, L8, L9 (13 issues) |
| `/adapt` | Dynamic Type, touch targets and small screens: C1, H6, M5 |
| `/colorize` | Contrast tokens: H1–H3 |
| `/optimize` | Performance: C4, H11, H12, M11, M12, M14 |
| `/normalize` | Token and theme drift: H10, M1, M4, L4–L6 |
| `/arrange` and `/distill` | Home first screen, Profile header and stat row: M2, M3, anti-pattern tell 1 |
| `/clarify` | Copy: H4, L2, L3, anti-pattern tell 2 |
| `/animate` | Reduce Motion gaps and pausing the 3D view: H9, M13 |
| `/polish` | Hero camera and thumbnail framing: H5, L1 |
| `/extract` | Duplicate components: L7 |
