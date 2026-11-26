# Writing exercise animations

Each exercise is one `Definitions/<id>.json5` file (JSON with comments, unquoted keys and trailing commas).
`stick-bake` turns every definition into `Baked/<id>.stk` (1–3 KB) and `Baked/catalog.json`, which the app bundles.

```bash
cd StickKit
swift run StickPreview          # live preview: edit a .json5, save, watch it update
swift run stick-bake            # bake everything, prints warnings
swift run stick-snapshot        # snapshots/contact-sheet.png: every exercise at 6 moments + side view
```

Both tools take folders too: `stick-bake <definitions-dir> <output-dir>` and
`stick-snapshot <output-dir> --baked <baked-dir>`.

**A definition is done when** it bakes with no warnings and its contact-sheet row looks like the real exercise
from both the three-quarter and side views.

## Coordinates

- Metres. **x** = the figure's left, **y** = up (floor is y = 0), **z** = the direction the figure faces.
- Angles in degrees.
- Give values for the **left** side; they're mirrored to the right (x negated). `…R` fields override the
  right side and are used exactly as written (not mirrored). Use them for one-sided moves (lunges, one-arm rows).

## The body (fixed proportions)

| Part | Length |
|---|---|
| upper arm / forearm | 0.29 / 0.26 → full reach shoulder→wrist **0.55** |
| thigh / shin | 0.43 / 0.42 → full reach hip→ankle **0.85** |
| foot (ankle→toe) | 0.14 |
| hip joints | ±0.10 from the hip centre |
| pelvis → chest → neck → head | built up the torso: pelvis = hips + 0.06·up, chest = pelvis + 0.31·up, neck = chest + 0.16·up, head = neck + 0.16 |
| shoulders | chest + 0.10·up, ±0.19 to the sides |
| radii | torso 0.15, thigh 0.086, shin 0.068, upper arm 0.06, forearm 0.052, head 0.128, foot 0.052 |

Standing defaults: hips `[0, 0.925, 0]`, ankles `[0.125, 0.08, 0]`, shoulders at y ≈ 1.40, wrists hang at y ≈ 0.87.

The torso is a capsule of radius 0.15 around the pelvis→chest line, so its back is 0.15 behind that line.
Use this to rest a lying figure on a bench: torso axis ≈ pad top + 0.15.

## Poses

```json5
poses: {
  top: {
    hips: [0, 0.925, 0],       // point midway between the hip joints
    torso: 0,                  // pitch: 0 upright, +90 face-down flat (head → +z), -90 face-up flat (head → -z)
    head: 0,                   // pitch relative to the torso, + tips the chin down
    ankle: [0.12, 0.08, 0],    // left ankle target (IK); setting it without `toe` re-derives a forward foot
    toe: [0.16, 0.04, 0.13],   // optional
    knees: [0.15, 0, 1],       // world direction the knee bends towards
    hand: { world: [0.22, 0.87, 0.07] },   // IK target, fixed in the world …
    // hand: { chest: [0.40, 0.13, -0.10] } // … or relative to the chest joint in torso space [out, up, forward]
    // arm: { dir: [0.1, -1, 0], bend: 90, toward: [0, 0, 1] }  // or by angles, no IK (curls, raises)
    elbows: [0.3, -1, -0.4],   // with `hand`: torso-space direction the elbow points [out, up, forward]
  },
  bottom: { extends: "top", hips: [0, 0.4, -0.18], torso: 45 },  // only what changes
}
```

- **`hand`** pins the wrist and solves the elbow. Use it whenever the hand holds something that has to stay
  put or move in a straight line: bars, handles, the floor in a push-up, a pull-up bar.
- **`arm`** sets the upper-arm direction and elbow bend directly. Use it when the forearm should swing in
  an arc: curls, raises, flyes, triceps extensions. `dir` and `toward` are torso-space [out, up, forward].
- A pose sets either `hand` or `arm` (per side), never both.
- The torso only pitches (no twist or side-bend). Skip moves that need rotation (Russian twists, side planks).

## Timeline

```json5
timeline: [
  { at: 0,    pose: "top" },
  { at: 0.35, pose: "top" },               // hold = same pose twice
  { at: 1.45, pose: "bottom" },            // ease defaults to "inOut"
  { at: 1.60, pose: "bottom" },
  { at: 2.50, pose: "top" },               // then wraps back to the first key at `duration`
],
```

- `duration` is one full rep including pauses, usually 2.4–3.2 s. Keys must be in order and below `duration`.
- `ease`: `inOut` (default), `in`, `out`, `linear`. To pass *through* a middle pose without stopping, ease
  `in` to it and `out` of it, with equal time either side.
- One key = a static hold (plank, wall sit); it's stored as a single frame.
- Poses blend in target space (hips, angles, hand targets), then IK runs per frame, so limbs never stretch.
  But blending in a straight line can leave a hand short of its target mid-move (shoulders travel on a curve
  when the torso tilts). The baker warns *"left hand can't reach its target"*. Fix it with a middle key
  (see `deadlift.json5`) or by moving the targets.

## Props

Held equipment follows the hands. Everything else is stored once.

| Prop | Example | Notes |
|---|---|---|
| `barbell` | `{ barbell: { plateRadius: 0.225 } }` | bar runs through both wrists. 0.225 = full plates (deadlift height); 0.13–0.17 for curls/rows/presses |
| `dumbbells` | `{ dumbbells: { axis: [1, 0, 0] } }` | one per hand; axis is the handle direction for the left hand |
| `dumbbell` | `{ dumbbell: { hand: "right", axis: [0, 0, 1] } }` | one hand only |
| `kettlebell` | `{ kettlebell: { hand: "left" } }` | bell hangs away from the elbow; for two hands put both wrists on one spot |
| `cable` | `{ cable: { from: [0, 2.1, 0.5], to: { joint: "wristL" }, handle: true } }` | line from a pulley to a hand; pair with `cableTower` |
| `flatBench` | `{ flatBench: { z: -0.25, height: 0.44, length: 1.2 } }` | along z |
| `inclineBench` | `{ inclineBench: { angle: 30, z: 0.1, seatHeight: 0.45 } }` | seat at z, back pad rises towards -z |
| `uprightBench` | `{ uprightBench: { z: 0 } }` | seat at z, back towards -z |
| `preacherBench` | `{ preacherBench: { z: 0 } }` | seat at z, sloped pad from (y 1.05, z+0.28) down to (y 0.80, z+0.48) |
| `pullupBar` | `{ pullupBar: { height: 2.25, z: 0 } }` | bar along x |
| `dipBars` | `{ dipBars: { height: 1.05, width: 0.55 } }` | two bars along z, ±width/2 in x |
| `plyoBox` | `{ plyoBox: { height: 0.45, z: 0.4 } }` | 0.6 × height × 0.45 box |
| `cableTower` | `{ cableTower: { x: 0, z: -0.6 } }` | 2.2 m frame with weight stack; add `cable`s for the pulleys |
| `box` | `{ box: { center: [..], size: [..], yaw: 0, color: "frame" } }` | fixed box |
| `cylinder` | `{ cylinder: { a: [..], b: [..], radius: 0.03, color: "steel" } }` | fixed cylinder |
| `link` | `{ link: { from: [..] or { joint, offset }, to: …, shape: "slab", width: 0.3, thickness: 0.07, color: "pad" } }` | stretched between two anchors; levers, rails, seat backs. Shapes: `cylinder`, `capsule`, `slab` |
| `attachedBox` | `{ attachedBox: { at: { joint: "ankleL", offset: [0, 0, 0.1] }, size: [..], color: "pad" } }` | box that moves with a joint: sleds, roller pads |

Anchors: `[x, y, z]` is fixed; `{ joint: "wristL", offset: [x, y, z] }` moves with a joint
(offset is in world space). Joints: `head neck chest pelvis shoulderL elbowL wristL shoulderR elbowR wristR
hipL kneeL ankleL toeL hipR kneeR ankleR toeR`.

Colours: `body head accent steel frame pad`. Machines: `frame` for steel tubes, `pad` for upholstery,
`accent` (blue) for weight plates and stacks, `steel` for bars and pins.

**Building machines**: put fixed parts in `box`/`link` with fixed anchors and moving parts in `link`/`attachedBox`
anchored to joints. A lever that pivots: `link` from the fixed pivot to `{ joint: "ankleL", offset: … }`.
Keep machines simple (5–10 pieces); a reader should recognise the machine, not count its bolts.

## Variants

An exercise that moves exactly like another (weighted or assisted versions) can borrow its animation instead of
defining poses. It costs no extra bytes; only the catalog fields are needed:

```json5
{
  name: "Weighted Pull-Up",
  reuses: "pull-up",
  equipment: "plate",
  tracking: "weightedReps",
  instructions: ["…"],
}
```

## Catalog fields

```json5
name: "Barbell Back Squat",
equipment: "barbell",              // barbell dumbbell kettlebell machine cable bodyweight plate band other
muscle: "quadriceps",              // primary
secondary: ["glutes", "hamstrings"],
// muscles: abdominals abductors adductors biceps calves chest forearms glutes hamstrings lats lower_back
//          quadriceps shoulders traps triceps upper_back full_body
tracking: "weightReps",            // weightReps (default) | reps | weightedReps | assistedReps | duration | distanceDuration
instructions: ["Short imperative steps.", "Three or four of them."],
thumbnail: 1.45,                   // optional: seconds into the rep for the list icon (default 45 % of duration)
```

## Checks the baker runs

- A hand or foot can't reach its target by more than 5 mm.
- Any body part, barbell plate, dumbbell or kettlebell goes below the floor (body parts get 1.5 cm of slack).
- Unknown poses, joints, colours, muscles, equipment or tracking values are errors.
