# The athlete model

Every exercise animation is drawn on a skinned human built from MakeHuman's assets.

`makehuman/` holds the source files, downloaded unchanged from
https://github.com/makehumancommunity/makehuman (`makehuman/data/…`). MakeHuman's assets (base mesh,
targets, rig, weights) are released under **CC0 1.0**, so they can ship in the app with no attribution or
fee. See `makehuman/LICENSE.md`. None of MakeHuman's AGPL program code is used.

| File | Use |
|---|---|
| `base.obj` | Neutral base body, plus helper meshes (eyes, tights) |
| `*-male-young.target` | Male shape, three ethnic blends mixed equally |
| `universal-male-young-maxmuscle-averageweight.target` | Muscle, applied at 150% (past MakeHuman's maximum) plus per-muscle "pump" for a bodybuilder build |
| `default.mhskel`, `default_weights.mhw` | Skeleton (163 bones) and skin weights |

Rebuild the app's model (`StickKit/Sources/StickKit/Resources/athlete.body`, about 650 KB) with:

```bash
cd StickKit && swift run -c release stick-body
```

The tool (`StickKit/Sources/stick-body/main.swift`):
- Shapes the body and scales it to the animation skeleton.
- Curls the fingers into a grip, with the thumb wrapped over them, and records each fist's grip centre and knuckle line.
  Keeps MakeHuman's open hand too (positions and normals for every finger vertex, plus the palm and finger directions), so the
  renderer can blend any hand from fist to flat: palms on the floor, a fingertip front rack, relaxed hands on the anatomy chart.
- Splits the torso at the mid-back spine joint: below it follows the hips, above it the chest, blended over the waist so a
  crunch curls smoothly.
- Maps MakeHuman's bones onto the 17 segments in `BodyRig.swift`, which our 19 animation joints drive.
- Paints shorts onto the body itself (a per-vertex distance to the hem, cut per pixel, so the edge stays crisp and skin can't poke through) and a buzz cut: a signed distance to a hairline that wraps the head (front, temples, sideburns, over the ears, nape), stored per vertex and cut per pixel with a soft edge, so it is smooth however the head is triangulated.
- Labels each vertex with the muscle under it, for highlighting worked muscles.
- Bakes crease shading.

Tune the muscle amount, finger curl, hairline and muscle regions in that file.

At runtime, `StickKit/Sources/StickKit/Grip.swift` closes each fist around what that hand holds. It handles barbells, dumbbells,
kettlebells, cable handles, machine handles and fixed bars. The knuckles line up with the handle. Movable equipment slides
out to the fist, while fixed bars and bars resting on the body stay put and the forearm meets them instead. A loaded bar
never goes into the floor. Check grips close up with:

```bash
cd StickKit && swift run -c release stick-snapshot out --baked ../Exercises/Baked --only deadlift,pull-up --light --hands
```
