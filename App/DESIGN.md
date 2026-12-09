# Spotter design: Plate & Chalk

**Subject.** An iPhone strength log used between sets, often in a dim gym with chalky hands. Its first job is
to log a set in one tap and get out of the way. Its second is to show the lift (the 3D figure) and how
you're progressing. The figure is the one thing no other logger has, so it gets the stage.

**Direction.** The look of a lifting platform: black rubber floor, chalk marks, bare steel, and the colours of
calibrated plates (red 25, blue 20, yellow 15, green 10, white 5). The plate colours are used only as a
data code, never as decoration.

## Colour

| Token | Hex | Use |
|---|---|---|
| Ink | `#000000` | Background. True black: OLED, dim gyms. |
| Iron | `#1B1C1F` | Cards and list rows. Matches the system grouped surface so Settings-style forms fit. |
| Steel | `#2A2C31` | Fields, chips, the unticked check, secondary buttons. |
| Chalk | `#F4F2ED` | Primary text, primary buttons (chalk pill, ink text), ticked sets. |
| Ash | `#8D9097` | Secondary text. |
| Plate yellow | `#FFC72C` | Live and earned only: running timers, the rest ring, records, streak, this week, and the plates on the figures. |
| Plate red / blue / green | `#E5403A` / `#3A78F2` / `#2BB673` | Supersets A/B/C (D is yellow). Failure set red, drop set blue. Destructive red. |

## Type

SF Pro **Expanded** (bold to heavy) for screen titles, routine names and every big number: timer, weights,
totals. SF Pro Text for everything else. Digits are monospaced wherever a number can change. Scale:
34 / 28 / 22 / 17 / 15 / 13. Sentence case everywhere: the set table reads "Set, Previous, kg, Reps", with no
all-caps labels and no "A · B" meta strings.

## Layout

Left-aligned. At most one **stage** per screen: a spotlit dark panel where the live figure performs.
Radii follow hierarchy: stage 28, cards 22, fields and rows 12, chips and buttons capsule. No shadows;
surfaces separate by tone.

```
Workout tab                      Logger                         Exercises
Thursday                 [+]     [v]                [Finish]    Exercises            [+]
M T W T F S S   7-week streak    Push Day                       (search)
┌ stage ──────────────────┐      42:10    4,210 kg   12 sets    [All][Chest][Back][Legs]…
│      (live figure)       │     ┌───────────────────────────┐  Chest
│ Push Day                 │     │ [fig] Bench Press      ⋯  │  ┌──────┐ ┌──────┐
│ 5 exercises, 16 sets     │     │ Set Previous  kg  Reps  ✓ │  │ fig  │ │ fig  │
│ [ Start Push Day ]       │     │  1  80×5     80   5   [✓] │  │Bench │ │Incl. │
└──────────────────────────┘     │  2  80×5     80   5   [ ] │  └──────┘ └──────┘
[ Start empty workout ]          │ [ Add set ]               │
Routines  [All] [Upper Lower]    └───────────────────────────┘
Pull                     (▶)     (rest: ◔ 1:24  −15 +15 Skip)
```

## Motion

- Responses use one fast spring (`snappy`, about 0.28 s).
- Ticking a set fills the check with chalk, gives the check a small bounce, plays a success haptic, and
  rolls the totals over (`numericText`).
- The rest timer rises from the bottom as a glass capsule with a draining yellow ring.
- Exercise tiles zoom into their detail page.
- One orchestrated moment: finishing a workout. Totals count up and records reveal one after another.
- With Reduce Motion on, everything becomes a plain crossfade.

## Studio theme (pass 3)

Inspired by a light fitness-app concept the user shared: white pages, pale grey cards, near-black hero
cards and primary pills, outlined chips, a black date pill, capsule bar charts, and one orange-red accent.

- Every token in `Theme` has a light and a dark value; Settings › Look › Appearance chooses Light, Dark, or Auto
  (the default, which follows the system). A panel can force dark with `.environment(\.colorScheme, .dark)` (the weekly
  progress card does).
- Light tokens: page `#FFFFFF`, card `#F3F3F4`, field `#E6E6E9`, text and buttons `#111113`, secondary
  `#86868C`, accent `#EE4B14`, hero card `#1E1E20`.
- The 3D figures stand in a light grey photo studio (`Backdrop.studio`) with charcoal plates and stacks,
  instead of the dark stage. `Backdrop.stage` is still used in dark mode.
- Stage panels: content sits on a sheet with a rounded top edge that rides up over the figure.
- Home: dark "This week's training" card (a ring against your weekly goal, which you can tap to change,
  plus your streak), a week strip with today as a black pill, then the routine stage and routine rows
  with large figures.
- Exercise detail: description, three facts in black circles, and a black Start / Add to workout pill.

## Movement realism (pass 6)

The skeleton has a 19th joint at the mid-back, and the pose builder moves the shoulder blades.
- **Spine:** the lower back follows the hips and the upper back the chest, blended over the waist, so a crunch curls.
- **Shoulder blades:** they lift, drop, squeeze and spread: shrugs, rows and pull-downs finish with the blades set,
  the bench press keeps them pinned, and the push-up spreads them at the top.
- **Open hands:** the athlete stores an open hand as well as the fist. Hands go flat on the floor (push-up, plank,
  mountain climber), hook the bar on the fingertips in the front-squat rack, and relax on the muscle chart.
- **Assistance machine:** assisted pull-ups and dips kneel on a pad that rides up and down on a lever.


## Form check against references (pass 7)

Every animation was compared side by side with a reference demonstration of the same exercise.
- **Cable crossover:** the towers stood level with the athlete, so the cables cut through his shoulders.
  They now stand a stride behind him and 2.6 m apart, so the cables come from above and behind. The rep
  is high-to-low, with the hands meeting in front of the waist.
- **New test:** `CableClearanceTests` fails if any cable passes more than 1 cm into the body.
- **Hair:** hair used to be a per-vertex material, so its colour bled across triangles in jagged
  sawtooth patches, and the forehead had no hair at all. It's now a signed distance to a hairline
  (forehead, slight temple recession, sideburns, over the ears, nape), cut per pixel with a soft edge
  like the shorts. Body model version 5.
- **Face:**
  - The muscle target eases off above the neck (`faceMuscle`) and the face is 5 % narrower.
  - The eyes have whites, an iris and a pupil, drawn as exact circles per pixel.
  - Brows, lash lines, the line between the lips and the nostrils are painted with the same field as
    the hair. Before, the face read as brutish, with black almond eyes and no brows.
- **Cable handles:** handles now set the grip direction (`handleAxis`).
  - Cable crossover: upright D-handles, a neutral grip with the palms facing in.
  - Cable lateral raise: the handle runs front to back, so the palm faces the hip at the start and
    points down at the top.
  - Seated cable row: a real V-handle, with two upright grips joined in a triangle to the cable.
- **Preacher curl:** the bar now stops in front of the chin, not the forehead.
- **Dumbbell fly:** the elbows bend more at the bottom.
- **Camera angles:**
  - The hip thrust is filmed from in front of the knees and above, because the plates hid the body.
  - The push-up, plank, mountain climber and step-up are filmed from the side. Head-on, the push-up
    and plank read as reaching arms, and the box hid the step-up's floor leg.
## Real athlete (pass 5)

Exercises are now performed by a skinned human built from MakeHuman's CC0 body (see
`Exercises/Model/README.md`). The renderer poses it each frame from the same 18 joints. The `.stk` files are
unchanged, and the shape figure below stays as a fallback if the model file is missing.
- Grey skin, dark shorts, a buzz cut, gripping hands, and a fine outline.
- The muscles each exercise works are coloured orange, its helper muscles a lighter orange. Creases are
  shaded darker.

## Muscled figure (pass 4)

The capsule mannequin is now an athletic figure, built at runtime in `StickKit/Stickman.swift` (`Anatomy`)
from the same 18 joints, so every `.stk` file works unchanged.
- A slim base body (core, rib cage, pelvis, tapered limbs, neck, head) carries the full ink outline for a
  clean silhouette.
- Ellipsoid muscles on top: pecs, abs, lats, traps, glutes, deltoids, biceps, triceps, forearms, quads,
  hamstrings, adductors, calves and shins. Each sits in a frame that follows its bone and the way the joint
  bends, so biceps stay at the front of the arm and calves at the back of the shin in any pose.
- Muscles get a thinner outline drawn as a soft crease in a darker shade of the skin (`color.w` scales the
  line), and every surface has a faint satin highlight.

## In-app controls (pass 2)

The app uses none of iOS's own menus, pickers, alerts or keyboards for its choices. Research on Hevy,
Strong, Ladder, Gravl and Strava showed that what separates premium loggers from basic ones is mostly here:
custom sheets, a number pad built for lifting, records flagged as they happen, and something to share.

- **Overlays** (`Design/Overlays.swift`): one floating bottom card (34 pt radius, drag to close) for
  everything.
  - `menu`: grouped icon rows; submenus slide in; destructive actions go last, in red.
  - `choose`: a list, or a grid of tiles for short values like rest times and RPE.
  - `confirm`: a red button for anything destructive.
  - `prompt`: a text field.
  - `toast`: a capsule under the navigation bar, optionally with an Undo button.
  - Each presentation level installs `.overlayHost()`.
- **Keypad** (`Design/Keypad.swift`):
  - Replaces the system number pad in the logger and the workout editor.
  - ± keys step by equipment: 2.5 kg for a barbell, 2 kg for dumbbells, 1 rep.
  - Next goes weight → reps → next set; "Complete set" ticks the set and moves on.
  - The pad shows the rest countdown and runs to the bottom edge of the screen.
- **Controls** (`Design/Controls.swift`):
  - SegmentedTabs: a chalk pill slides between segments.
  - A plate-yellow toggle.
  - An in-page search field.
  - RowGroup and ValueRow settings cards.
  - A stepper.
  - A month-grid date sheet.
- **Moments**:
  - A Record badge replaces the Previous value the instant a set beats your history.
  - Deletes are immediate, with Undo.
  - Tapping the rest bar opens the rest stage: the next exercise performing, a big countdown, and the target.
  - A 4:5 share card after a workout.
- The system share sheet, photo picker, file picker and Health permission prompt stay as they are; users
  expect them.

## Review against the generic default

1. True black with one bright accent is the stock "dark fitness app" look. To avoid it, primary actions are
   chalk, not yellow. Yellow is rationed to live and earned states, and the plate set is a working data code
   tied to lifting.
2. Identical rounded cards everywhere is the SaaS kit. To avoid it, radii follow hierarchy, and set rows form
   a table inside the exercise card rather than cards of their own. Home leads with the stage, and History
   uses a date column.
3. The old ALL-CAPS set headers and "Barbell · Chest" strings were template chrome, so both are replaced.

## Notes for later passes

- Tried: monochrome chalk UI plus yellow. Not tried yet: a light "chalkboard" theme.
- The stage colours are set in StickKit's background shader. Keep `Theme.stageTop`/`stageFloor` in sync.

## Name and icon

- **Name:** Spotter. The Xcode project and Swift types keep the working name `Lift`.
- **Icon:** a layered Icon Composer document (`App/Sources/AppIcon.icon`), generated by
  `App/Icon/make-icon.py`. It's a barbell bent into an S: the bar is the letter, and each end runs straight
  out sideways and carries two plates and a sleeve. The mark glows in an amber-to-orange gradient on near-black,
  the same in light and dark mode; in tinted and clear modes it goes white. The plates are a separate glass
  layer, and the system adds the Liquid Glass depth.
- **Why this design:**
  - **The first two attempts were rejected.** A rendered 3D athlete had too much detail and a baked-in glow.
    A cropped lifter pictogram read as clip art.
  - **Dribbble review (31 icon shots):** the attractive ones (Comet, Drafts, Bolt, Todoist, Screen Studio) share
    one chunky rounded shape in white on a rich gradient, with soft depth.
  - **Category:** nobody in strength apps owns an S, and the warm gradient sets it apart from Strava's flat orange.
  - **Options considered:** `App/Icon/icon-options-2.png`. A plain S looked good but said nothing about
    lifting, which led to the barbell-S (`icon-options-3.png`). White on orange wasn't eye-catching enough
    on a busy home screen. Of eight bolder treatments (`icon-options-4.png`), the glowing mark on black had the
    most contrast on any wallpaper and looks like no other strength app.
- **Screenshots, not the icon, carry the 3D athlete.** Most visitors only see the first two, so the
  form demo goes first, large, with a short caption.

## Accessibility pass (from AUDIT.md)

- **Dynamic Type:** `Font.display`/`Font.number` and every text `.system(size:)` go through
  `TypeScale.size(_:)`. It scales each design size along the curve of the nearest system text style, capped for big
  display numbers. RootView rebuilds its content when the text size changes, because SwiftUI only re-scales
  fonts built from text styles. Icons keep their size, because they sit in fixed-size buttons. The share image always
  renders at the design size.
- **Contrast:** light `ash` is now `#66666B` (4.6:1 on steel). Small text uses `signalText` (`#C43A0C`) and
  `positiveText` instead of the raw `signal` and plate colours, which stay for fills, dots and rings. Superset tags
  keep the plate-coloured dot, with chalk text.
- **VoiceOver:**
  - In-app cards are modal: the page behind them is hidden and focus moves into the card.
  - With VoiceOver on, the logger uses real text fields instead of the custom keypad.
  - Keypad fields are adjustable for Switch Control.

## Home redesign (after a Dribbble review)

The old Home was the common "dark weekly-progress card with a ring, then a date strip" template. Now:
- **Hero first:** today's workout leads, with the 3D athlete large (36 % of the screen height, 240–340 pt) demonstrating
  the first exercise. A "First up: …" label sits top-left and the athlete holds its chosen angle (no idle spin, so
  a plate never drifts in front of the face). Then the routine name, and Start on the first screen of every iPhone.
- **This week:** a seven-day strip under the hero. Trained days are filled signal circles with a tick, today is
  ringed, and future days are outlined. The streak sits in the header and the weekly goal on a tappable line
  underneath. This replaces the ring card and the dot calendar.

## Pass from yum references (real shipped apps)

- **Finish screen → celebration**, after Strong's "Congratulations!" and Mimo's "Lesson complete!".
  - A burst of stars pops out in a fan, with a trophy at the centre when there's a record.
  - Then a centred headline, and three counting numbers in one outlined strip.
  - Last, a weekly-goal bar that fills to include the workout just finished.
  - It replaced the 3D stage, which still appears on the share card.
- **Inline rest bar**, after Strong's logger. Ticking a set drops a signal-orange bar under that row, and it drains
  as the rest counts down. The time is drawn twice (chalk on the track, ink on the fill) so it reads over both.
  Tapping it opens the full rest stage. The floating rest bar with −15, +15 and Skip stays.
- **Profile streak card**, after Lifesum. Two calm columns, current streak and longest streak, replace the giant
  orange number, the hero-metric tell from the audit.
- **Stat tiles** set a trailing unit smaller and lighter ("142,718 kg"), so the number carries the tile.
