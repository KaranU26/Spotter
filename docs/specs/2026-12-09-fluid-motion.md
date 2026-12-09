# Fluid motion for exercise animations

Date: 2026-12-09 · Author: Opus (lead) · Implementer: Sonnet · Reviewer: Astra

## Goal

Make every exercise animation move like a body, not like one rigid blend between two poses. The reference is
the Repio app: nothing is ever frozen, body parts move on slightly different timing, and it renders at the
display's full rate.

What we measured on today's baked files (`Exercises/Baked/back-squat.stk`, `pull-up.stk`):

- 24 frames per rep, about **8 samples a second**.
- **Every joint follows the same speed curve.** In the pull-up, pelvis, chest, head and knee speeds match frame
  for frame: the hanging legs are welded to the hips.
- **Holds are dead still** (speed exactly 0 for whole frames), and the default ease (smoothstep) starts and
  stops with a jolt in acceleration.
- Drawing is capped at 60 fps even on 120 Hz ProMotion iPhones.

## What changes (user-visible)

1. Animations draw at up to 120 fps on ProMotion iPhones (30 in Low Power Mode, unchanged).
2. The default `inOut` ease becomes quintic (smootherstep): moves gather speed and settle with no jolt.
3. A bake-time **secondary motion** layer, applied automatically to every exercise with more than one key:
   - *Overlapping action*: upper back (`spine`) trails the hips/torso by 0.05 s, shoulder blades 0.07 s,
     legs (ankle, toe, knee direction) 0.06 s but only legs whose ankle is above 0.15 m in every key (a foot
     that touches the floor lands on time), arms placed by angle (`arm:`) 0.08 s. Hands placed with
     `hand:` (bars, floor, chest) are never delayed, so contacts stay exactly where they are.
   - *Follow-through*: the head's world pitch rides a damped spring (2.5 Hz, damping 0.6, capped at 10°).
     It trails when the torso speeds up, overshoots a touch when it stops, and settles during the hold.
4. Frames are stored **30 per second of rep** (90 for a 3 s rep), in a new `.stk` version 3 that stores
   point-major second-order deltas compressed with DEFLATE. Files get *smaller* (prototype: about 51 KB for
   all 71, largest about 1.3 KB, versus 276 KB on disk today). Version 2 files still load.

## Non-goals

- No re-authoring of any `Exercises/Definitions/*.json5` file. No new key poses.
- No breathing or motion for single-key static holds (plank, wall sit stay one frame).
- No change to the renderer, shaders, camera, the athlete body, grips, props, or any App Swift source.
- No themed or event scenes.

## Standing rules for the implementer

- Follow this spec literally, step by step, in order. Make no design decisions.
- If the code doesn't match a "before" snippet, or a step can't be done as written, or a command's result differs
  from the expected result, **stop and report** (what you ran, the full output, the file and line). Do not
  improvise a fix.
- Do not commit. Do not touch any file not named in this spec. In particular, these files have the owner's
  uncommitted work in them and must not be edited: `App/Sources/**`, `App/Tests/**`,
  `docs/specs/2026-12-04-batch4-hardening.md`.
- Paths below are relative to the repo root `/Users/karan/Developer/workout-app`.

## Existing code you need (read, don't change unless a step says so)

- `StickKit/Sources/StickAuthoring/IK.swift` lines 4–7: `easeInOut(_:)` (smoothstep). Only caller:
  `Definition.swift` line 58.
- `StickKit/Sources/StickAuthoring/Definition.swift` lines 52–63: `enum Ease` with `apply(_:)`; line 31–32:
  `samples` doc comment.
- `StickKit/Sources/StickAuthoring/Solver.swift` lines 39–84: `struct PoseParams` (fields `hips`, `torso`,
  `spine`, `head`, `scapulae`, `ankles`, `toes`, `kneePoles`, `arms`, `elbowPoles`) and `mix`. `ArmTarget` (lines
  24–36) has cases `.world`, `.chest`, `.fk`. The head's world pitch is `torso + spine + head`
  (Solver.swift line 200). Hip joints are `hips + [±Body.hipHalfWidth, 0, 0]` (line 209).
- `StickKit/Sources/StickAuthoring/Body.swift`: `Body.thigh` 0.43, `Body.shin` 0.42, `Body.hipHalfWidth` 0.10.
- `StickKit/Sources/StickAuthoring/Generator.swift`: `defaultSamples` (line 29), the sampling loop in
  `generate(_:id:)` (lines 47–58), `paramsAt(_:keys:poses:duration:)` (lines 144–163), `resolvePoses` (line 124).
- `StickKit/Sources/StickKit/StickFormat.swift`: layout doc (lines 4–22), `StickFormatError` (lines 24–33),
  `encoded()` (lines 42–85), `init(data:)` (lines 87–167), `ByteWriter`, `ByteReader`.
- `StickKit/Sources/StickKit/RenderPolicy.swift` lines 14–17: `framesPerSecond(lowPower:)`.
- Tests: `StickKit/Tests/StickKitTests/StickFormatTests.swift` (private helpers `generated` and `exercise(_:)` at
  the top; suites `StickFormatTests`, `DefinitionTests`, `ExerciseTests`, `GeneratorTests`, `IKTests`),
  `StickKit/Tests/StickKitTests/RenderPolicyTests.swift`.
- Baseline: `cd StickKit && swift test` passes 23 tests in 8 suites today.

---

## Step 1 — Quintic default ease

### 1a. `StickKit/Sources/StickAuthoring/IK.swift`

Add this function directly after the closing `}` of `easeInOut` (after line 7). Do not change `easeInOut`.

```swift

/// Quintic ease (6t⁵ − 15t⁴ + 10t³). Like `easeInOut`, but acceleration also starts and ends at zero,
/// so a move gathers speed and settles the way a body does instead of jolting into motion.
public func smootherstep(_ t: Float) -> Float {
    let u = min(max(t, 0), 1)
    return u * u * u * (u * (u * 6 - 15) + 10)
}
```

### 1b. `StickKit/Sources/StickAuthoring/Definition.swift`

Before (line 58):

```swift
        case .inOut: easeInOut(t)
```

After:

```swift
        case .inOut: smootherstep(t)
```

Run: `cd StickKit && swift build` → expect `Build complete!`.

---

## Step 2 — New file `StickKit/Sources/StickAuthoring/SecondaryMotion.swift`

Create it with exactly this content:

```swift
import simd
import StickKit

/// Bake-time motion layer: turns a timeline of key poses into movement that reads as a body rather than
/// one rigid blend. Without it every joint starts, peaks and stops on the same frame, and holds are frozen.
///
/// - Overlapping action: the upper back, shoulder blades, legs and free-swinging arms each follow the timeline
///   a few hundredths of a second behind the hips and torso, so a move ripples through the body. Hands placed
///   with `hand` (on a bar, the floor or the chest) are never delayed, so contacts stay put.
/// - Follow-through: the head is a damped spring on its world pitch. It trails when the torso speeds up,
///   overshoots a little when it stops, and settles during the hold.
enum SecondaryMotion {
    /// Frames stored per second of rep when a definition doesn't set `samples`.
    static let samplesPerSecond: Float = 30
    /// How far each part trails the hips and torso, in seconds.
    static let spineLag: Float = 0.05
    static let scapulaLag: Float = 0.07
    static let legLag: Float = 0.06
    static let freeArmLag: Float = 0.08
    /// Head spring: natural frequency (Hz), damping ratio, and the most it may trail or lead the authored
    /// pitch (radians).
    static let headFrequency: Float = 2.5
    static let headDamping: Float = 0.6
    static let headMaxLag: Float = 10 * .pi / 180
    /// Spring integration rate, and how many whole reps to run before recording so the loop is seamless.
    static let stepsPerSecond: Float = 240
    static let warmUpLoops = 2
    /// A delayed foot is kept this far inside full leg reach.
    static let legReachMargin: Float = 0.005
    /// A leg trails the body only if its ankle is above this height (metres) in every key pose.
    static let freeFootHeight: Float = 0.15

    /// Frames for one rep: `samplesPerSecond` of them, at least 2.
    static func sampleCount(duration: Float) -> Int {
        max(Int((duration * samplesPerSecond).rounded()), 2)
    }

    /// The timeline at `time` with each body part on its own delay. The head is left as authored;
    /// `springHead` replaces it.
    static func layered(_ time: Float, keys: [KeySpec], poses: [String: PoseParams], duration: Float) -> PoseParams {
        func at(_ lag: Float) -> PoseParams {
            var t = (time - lag).truncatingRemainder(dividingBy: duration)
            if t < 0 { t += duration }
            return Generator.paramsAt(t, keys: keys, poses: poses, duration: duration)
        }
        var out = at(0)
        out.spine = at(spineLag).spine
        out.scapulae = at(scapulaLag).scapulae

        let legs = at(legLag)
        let reach = Body.thigh + Body.shin - legReachMargin
        for (i, sign) in [(0, Float(1)), (1, Float(-1))] {
            // Only legs that hang free trail the body (pull-ups, hanging raises, leg extensions). A foot that
            // touches the floor in any key must land on time, or the body arrives first and folds the leg into
            // the floor (mountain climbers) or stretches it past reach (calf raises).
            guard keys.allSatisfy({ poses[$0.pose]!.ankles[i].y > freeFootHeight }) else { continue }
            let hip = out.hips + SIMD3<Float>(sign * Body.hipHalfWidth, 0, 0)
            var ankle = legs.ankles[i]
            var toe = legs.toes[i]
            // A delayed foot can end up further from the hip than the leg reaches (the hips rising fast in a
            // pull-up). Pull it back in along the same line, toe with it, so the leg is never stretched more than
            // full reach or than the authored pose already stretches it.
            let limit = max(reach, simd_distance(out.ankles[i], hip))
            if simd_distance(ankle, hip) > limit {
                let fixed = hip + simd_normalize(ankle - hip) * limit
                toe += fixed - ankle
                ankle = fixed
            }
            out.ankles[i] = ankle
            out.toes[i] = toe
            out.kneePoles[i] = legs.kneePoles[i]
        }

        let arms = at(freeArmLag)
        for i in 0..<2 {
            // Only arms placed by angle swing freely. Hands on a bar, the floor or the chest stay on time.
            if case .fk = out.arms[i], case .fk = arms.arms[i] {
                out.arms[i] = arms.arms[i]
                out.elbowPoles[i] = arms.elbowPoles[i]
            }
        }
        return out
    }

    /// The head's pitch (relative to the upper torso, like `PoseParams.head`) at each of `times`. Its world pitch
    /// runs through a damped spring for `warmUpLoops` reps, then the next rep is recorded, so the last frame
    /// flows into the first. `times` must be increasing and within 0 ..< duration.
    static func springHead(at times: [Float], keys: [KeySpec], poses: [String: PoseParams], duration: Float) -> [Float] {
        func target(_ t: Float) -> (world: Float, torso: Float) {
            let p = layered(t, keys: keys, poses: poses, duration: duration)
            return (p.torso + p.spine + p.head, p.torso + p.spine)
        }
        let omega = 2 * Float.pi * headFrequency
        var angle = target(times[0]).world
        var velocity: Float = 0
        var heads = [Float](repeating: 0, count: times.count)
        for loop in 0...warmUpLoops {
            for k in times.indices {
                let goal = target(times[k])
                if loop == warmUpLoops {
                    let trail = min(max(angle - goal.world, -headMaxLag), headMaxLag)
                    heads[k] = goal.world + trail - goal.torso
                }
                let end = k + 1 < times.count ? times[k + 1] : duration + times[0]
                let steps = max(Int(((end - times[k]) * stepsPerSecond).rounded(.up)), 1)
                let h = (end - times[k]) / Float(steps)
                for s in 1...steps {
                    let pull = target(times[k] + Float(s) * h).world
                    velocity += (omega * omega * (pull - angle) - 2 * headDamping * omega * velocity) * h
                    angle += velocity * h
                }
            }
        }
        return heads
    }
}
```

Run: `cd StickKit && swift build` → expect `Build complete!`.

---

## Step 3 — Use the motion layer in the generator

### 3a. `StickKit/Sources/StickAuthoring/Generator.swift`

Delete this line (line 29) and nothing else around it:

```swift
    static let defaultSamples = 24
```

Before (lines 47–53):

```swift
        let sampleCount = max(definition.samples ?? defaultSamples, 1)
        var frames: [[SIMD3<Float>]] = []
        var problems = Problems()
        for k in 0..<sampleCount {
            let time = Float(k) / Float(sampleCount) * duration
            let params = paramsAt(time, keys: keys, poses: poses, duration: duration)
            let solved = Solver.solve(params)
```

After:

```swift
        let sampleCount = max(definition.samples ?? SecondaryMotion.sampleCount(duration: duration), 1)
        let times = (0..<sampleCount).map { Float($0) / Float(sampleCount) * duration }
        // A single key is a static hold (plank, wall sit): no motion layer, so it stays one frame.
        let moving = keys.count > 1
        let heads = moving ? SecondaryMotion.springHead(at: times, keys: keys, poses: poses, duration: duration) : []
        var frames: [[SIMD3<Float>]] = []
        var problems = Problems()
        for (k, time) in times.enumerated() {
            var params = moving
                ? SecondaryMotion.layered(time, keys: keys, poses: poses, duration: duration)
                : paramsAt(time, keys: keys, poses: poses, duration: duration)
            if moving { params.head = heads[k] }
            let solved = Solver.solve(params)
```

Everything after `let solved = Solver.solve(params)` in that loop stays exactly as it is.

### 3b. `StickKit/Sources/StickAuthoring/Definition.swift`

Before (line 31):

```swift
    /// Evenly spaced frames stored in the file. Defaults to 24.
```

After:

```swift
    /// Evenly spaced frames stored in the file. Defaults to 30 per second of rep (`SecondaryMotion.samplesPerSecond`).
```

Run: `cd StickKit && swift build` → expect `Build complete!` (no `defaultSamples` errors; if another file
references `defaultSamples`, stop and report).

---

## Step 4 — `.stk` version 3 (compressed, delta-coded frames)

All edits in `StickKit/Sources/StickKit/StickFormat.swift`.

### 4a. Layout doc comment

Replace lines 4–14 (from `/// \`.stk\` file layout, version 2.` through
`///     frames          frameCount × pointCount × (i16 x, i16 y, i16 z)`) with:

```swift
/// `.stk` file layout, version 3. All numbers little-endian; positions are signed 16-bit millimetres
/// (±32 m at 1 mm), which is far finer than the eye can see on a phone.
///
///     "STK1"                      4 bytes  magic
///     version         u8          3 (version 2 is still read; see below)
///     pointCount      u8          19 skeleton joints + extra prop points
///     frameCount      u16
///     durationMs      u16
///     propCount       u8
///     props           …           see `Prop` tags below
///     frameBytes      u32         length of the compressed block that follows
///     frames          frameBytes  DEFLATE (as `NSData.CompressionAlgorithm.zlib` writes it) of
///                                 frameCount × pointCount × 3 i16, point-major: for each point, for each axis
///                                 (x, y, z), every frame in order. Each value is the position in millimetres
///                                 minus a prediction from the frames before it: 0 for the first frame, the
///                                 first frame for the second, then 2 × previous − the one before (constant
///                                 speed). Arithmetic wraps at 16 bits. Smooth motion leaves tiny numbers,
///                                 which DEFLATE packs to a fraction of their size.
///
/// Version 2 had no frameBytes and stored frames as plain frameCount × pointCount × (i16 x, i16 y, i16 z).
```

Leave the `/// Prop tags:` part of the comment and everything below it unchanged.

### 4b. New error case

Before:

```swift
    case trailingBytes(Int)
}
```

After:

```swift
    case trailingBytes(Int)
    /// The compressed frames don't unpack to frameCount × pointCount positions.
    case badFrameData
}
```

### 4c. Version constant

Before: `    static let version: UInt8 = 2`
After:  `    static let version: UInt8 = 3`

### 4d. Writing frames in `encoded()`

Before (end of `encoded()`):

```swift
        for frame in frames {
            for p in frame { w.position(p) }
        }
        return w.data
```

After:

```swift
        let packed = Self.packFrames(frames, pointCount: pointCount)
        w.u32(UInt32(packed.count))
        w.bytes(Array(packed))
        return w.data
```

### 4e. Version check in `init(data:)`

Before:

```swift
        guard version == Self.version else { throw StickFormatError.unsupportedVersion(version) }
```

After:

```swift
        guard version == 2 || version == Self.version else { throw StickFormatError.unsupportedVersion(version) }
```

### 4f. Reading frames in `init(data:)`

Before:

```swift
        var frames: [[SIMD3<Float>]] = []
        frames.reserveCapacity(frameCount)
        for _ in 0..<frameCount {
            frames.append(try (0..<pointCount).map { _ in try r.position() })
        }
        guard r.remaining == 0 else { throw StickFormatError.trailingBytes(r.remaining) }
```

After:

```swift
        var frames: [[SIMD3<Float>]] = []
        if version == 2 {
            frames.reserveCapacity(frameCount)
            for _ in 0..<frameCount {
                frames.append(try (0..<pointCount).map { _ in try r.position() })
            }
        } else {
            let length = Int(try r.u32())
            frames = try Self.unpackFrames(Data(try r.bytes(length)), frameCount: frameCount, pointCount: pointCount)
        }
        guard r.remaining == 0 else { throw StickFormatError.trailingBytes(r.remaining) }
```

### 4g. Pack/unpack helpers

Insert these three functions inside `extension StickAnimation`, directly after the closing `}` of
`public init(contentsOf url: URL) throws { … }` and before the extension's closing `}`:

```swift

    /// Point-major, second-order-delta, DEFLATE-compressed frames (see the layout above).
    static func packFrames(_ frames: [[SIMD3<Float>]], pointCount: Int) -> Data {
        var raw = ByteWriter()
        for point in 0..<pointCount {
            for axis in 0..<3 {
                var previous: Int16 = 0, beforeThat: Int16 = 0
                for (f, frame) in frames.enumerated() {
                    let value = ByteWriter.signedMM(frame[point][axis])
                    raw.i16(value &- predicted(frame: f, previous: previous, beforeThat: beforeThat))
                    beforeThat = previous
                    previous = value
                }
            }
        }
        guard let packed = try? (raw.data as NSData).compressed(using: .zlib) else {
            preconditionFailure("DEFLATE compression of \(raw.data.count) bytes failed")
        }
        return packed as Data
    }

    static func unpackFrames(_ packed: Data, frameCount: Int, pointCount: Int) throws -> [[SIMD3<Float>]] {
        guard let unpacked = try? (packed as NSData).decompressed(using: .zlib) else {
            throw StickFormatError.badFrameData
        }
        let raw = unpacked as Data
        guard raw.count == frameCount * pointCount * 6 else { throw StickFormatError.badFrameData }
        var r = ByteReader(raw)
        var millimetres = [SIMD3<Int16>](repeating: .zero, count: frameCount * pointCount)
        for point in 0..<pointCount {
            for axis in 0..<3 {
                var previous: Int16 = 0, beforeThat: Int16 = 0
                for f in 0..<frameCount {
                    let value = try r.i16() &+ predicted(frame: f, previous: previous, beforeThat: beforeThat)
                    millimetres[f * pointCount + point][axis] = value
                    beforeThat = previous
                    previous = value
                }
            }
        }
        return (0..<frameCount).map { f in
            (0..<pointCount).map { point in
                let m = millimetres[f * pointCount + point]
                return SIMD3<Float>(Float(m.x), Float(m.y), Float(m.z)) / 1000
            }
        }
    }

    /// Where the next value is expected: nothing yet, then standing still, then carrying on at the same speed.
    private static func predicted(frame: Int, previous: Int16, beforeThat: Int16) -> Int16 {
        switch frame {
        case 0: 0
        case 1: previous
        default: (previous &* 2) &- beforeThat
        }
    }
```

### 4h. 32-bit integers in `ByteWriter` and `ByteReader`

In `struct ByteWriter`, directly after the line `    mutating func i16(_ v: Int16) { u16(UInt16(bitPattern: v)) }`, add:

```swift
    mutating func u32(_ v: UInt32) { u16(UInt16(v & 0xFFFF)); u16(UInt16(v >> 16)) }
```

In `struct ByteReader`, directly after the line `    mutating func i16() throws -> Int16 { Int16(bitPattern: try u16()) }`, add:

```swift
    mutating func u32() throws -> UInt32 {
        let low = UInt32(try u16())
        let high = UInt32(try u16())
        return low | high << 16
    }
```

Run: `cd StickKit && swift build` → expect `Build complete!`.

---

## Step 5 — 120 fps on ProMotion

### 5a. `StickKit/Sources/StickKit/RenderPolicy.swift`

Before:

```swift
    /// 30 in Low Power Mode, else 60.
    public static func framesPerSecond(lowPower: Bool) -> Int {
        lowPower ? 30 : 60
    }
```

After:

```swift
    /// 30 in Low Power Mode, else 120. Displays cap it at their own rate (60 on iPhones without ProMotion), and
    /// iPhones only go above 60 with `CADisableMinimumFrameDurationOnPhone` in the app's Info.plist.
    public static func framesPerSecond(lowPower: Bool) -> Int {
        lowPower ? 30 : 120
    }
```

### 5b. `App/project.yml`

Before (target `Lift`, `info:` block, around line 40):

```yaml
    info:
      path: Config/Lift-Info.plist
      properties:
        CFBundleURLTypes:
```

After:

```yaml
    info:
      path: Config/Lift-Info.plist
      properties:
        CADisableMinimumFrameDurationOnPhone: true
        CFBundleURLTypes:
```

Do **not** add it to the widget target's `info:` block (`Widgets/Info.plist`).

Run: `cd App && xcodegen` → expect it to finish with `Created project at …/Lift.xcodeproj`.
Then: `git diff App/Config/Lift-Info.plist` → expect the only change to be these two added lines (indentation as
the file uses):

```xml
	<key>CADisableMinimumFrameDurationOnPhone</key>
	<true/>
```

If the diff shows anything else, stop and report it.

---

## Step 6 — Tests

### 6a. `StickKit/Tests/StickKitTests/RenderPolicyTests.swift`

Before:

```swift
    @Test func framesPerSecondHalvesInLowPower() {
        #expect(RenderPolicy.framesPerSecond(lowPower: true) == 30)
        #expect(RenderPolicy.framesPerSecond(lowPower: false) == 60)
    }
```

After:

```swift
    @Test func framesPerSecondDropsInLowPower() {
        #expect(RenderPolicy.framesPerSecond(lowPower: true) == 30)
        #expect(RenderPolicy.framesPerSecond(lowPower: false) == 120)
    }
```

### 6b. `StickKit/Tests/StickKitTests/StickFormatTests.swift` — format tests

In `struct StickFormatTests`, directly after the closing `}` of `rejectsDamagedFiles()`, add:

```swift

    @Test func writesCompressedVersion3() throws {
        let squat = try exercise("back-squat").animation
        let data = squat.encoded()
        #expect(data[4] == 3)
        // Point-major second-order deltas + DEFLATE: well under a quarter of the plain positions.
        #expect(data.count < squat.frames.count * squat.pointCount * 6 / 4)
    }

    @Test func readsVersion2Files() throws {
        // Version 2: plain positions, no compression. One frame, 19 points, 3 s, no props.
        var bytes: [UInt8] = Array("STK1".utf8) + [2, 19, 1, 0, 0xB8, 0x0B, 0]
        for j in 0..<19 {
            for mm: Int16 in [Int16(j * 10), 1000, -5] {
                let u = UInt16(bitPattern: mm)
                bytes += [UInt8(u & 0xFF), UInt8(u >> 8)]
            }
        }
        let animation = try StickAnimation(data: Data(bytes))
        #expect(animation.frames.count == 1)
        #expect(abs(animation.duration - 3) < 0.001)
        #expect(simd_distance(animation.frames[0][3], [0.03, 1, -0.005]) < 1e-6)
    }

    @Test func rejectsFrameDataThatUnpacksToTheWrongSize() throws {
        // Same file, but the header claims one frame fewer than the compressed block holds.
        var data = try exercise("back-squat").animation.encoded()
        let frames = UInt16(data[6]) | UInt16(data[7]) << 8
        data[6] = UInt8((frames - 1) & 0xFF)
        data[7] = UInt8((frames - 1) >> 8)
        #expect(throws: StickFormatError.badFrameData) { try StickAnimation(data: data) }
    }
```

### 6c. Same file — size budget

In `struct DefinitionTests`, before:

```swift
    func fitsTheSizeBudget(id: String) throws {
        // 24 frames of 19 joints plus a moving prop point or two.
        #expect(try exercise(id).animation.encoded().count < 3 * 1024 + 256)
    }
```

After:

```swift
    func fitsTheSizeBudget(id: String) throws {
        // 30 frames a second of 19 joints (plus a prop point or two), delta-coded and compressed.
        #expect(try exercise(id).animation.encoded().count < 2 * 1024)
    }
```

### 6d. Same file — seamless loop for every exercise

In `struct DefinitionTests`, directly after the closing `}` of `baselineIsPlayableAndLoops(id:)`, add:

```swift

    /// The head spring runs for a couple of reps before recording, so the last frame flows into the first
    /// like any other pair of frames.
    @Test(arguments: ids)
    func loopSeamIsAsSmoothAsTheRest(id: String) throws {
        let frames = try exercise(id).animation.frames
        guard frames.count > 2 else { return }
        func step(_ i: Int) -> Float {
            zip(frames[i], frames[(i + 1) % frames.count]).map { simd_distance($0, $1) }.max()!
        }
        let seam = step(frames.count - 1)
        let largest = (0..<frames.count - 1).map(step).max()!
        #expect(seam <= largest * 1.5 + 0.001, "seam \(seam) m vs largest step \(largest) m")
    }
```

### 6e. Same file — new suite for the motion layer

Append at the very end of the file:

```swift

@Suite("Secondary motion")
struct SecondaryMotionTests {
    @Test func defaultEaseStartsAndStopsWithoutAJolt() {
        #expect(Ease.inOut.apply(0) == 0)
        #expect(Ease.inOut.apply(1) == 1)
        #expect(abs(Ease.inOut.apply(0.5) - 0.5) < 1e-6)
        // Smoothstep would already be at 0.0012 here; the quintic has barely moved.
        #expect(Ease.inOut.apply(0.02) < 0.0001)
        #expect(Ease.inOut.apply(0.98) > 0.9999)
    }

    @Test func movingExercisesAreSampledThirtyTimesASecond() throws {
        #expect(try exercise("back-squat").animation.frames.count == 90)   // 3.0 s
        #expect(try exercise("pull-up").animation.frames.count == 84)      // 2.8 s
    }

    /// Overlapping action: the hanging legs rise a beat after the hips instead of in lockstep.
    @Test func legsTrailTheHipsInAPullUp() throws {
        let pullUp = try exercise("pull-up").animation
        func halfwayUp(_ joint: Joint) -> Double {
            let n = 1200
            let times = (0..<n).map { Double($0) / Double(n) * Double(pullUp.duration) }
            let heights = times.map { pullUp.points(at: $0)[joint.rawValue].y }
            let middle = (heights.min()! + heights.max()!) / 2
            return times[heights.firstIndex { $0 > middle }!]
        }
        let lag = halfwayUp(.ankleL) - halfwayUp(.pelvis)
        #expect(lag > 0.03, "ankles reach halfway \(lag) s after the pelvis")
    }

    /// Follow-through: the head trails the torso through the move, but never by more than the cap.
    @Test func headFollowsThroughWithoutFlopping() throws {
        let definition = try exercise("back-squat").definition
        let poses = try Generator.resolvePoses(definition)
        let keys = try #require(definition.timeline)
        let duration = try #require(definition.duration)
        let times = (0..<90).map { Float($0) / 90 * duration }
        let heads = SecondaryMotion.springHead(at: times, keys: keys, poses: poses, duration: duration)
        let authored = times.map { SecondaryMotion.layered($0, keys: keys, poses: poses, duration: duration).head }
        let gaps = zip(heads, authored).map { abs($0 - $1) }
        #expect(gaps.max()! > 0.5 * .pi / 180)
        #expect(gaps.max()! <= SecondaryMotion.headMaxLag + 1e-4)
    }
}
```

Run: `cd StickKit && swift test 2>&1 | tail -30` → expect `Test run with 31 tests in 9 suites passed`
(23 existing + 3 format + 1 loop seam + 4 secondary motion; the renamed one doesn't change the count). Every test
must pass.

If `generatesWithoutWarnings`, `cablesClearTheBody`, `fitsTheSizeBudget`, `legsTrailTheHipsInAPullUp` or any
other test fails: **stop and report** the failing test names, their arguments (exercise ids) and the full
failure messages. Do not change any constant in `SecondaryMotion` or any definition file to make them pass.

---

## Step 7 — Bake

Run: `cd StickKit && swift run stick-bake 2>&1 | tail -80`

Expect: every line `✓ …`, a final line `71 baked, 0 failed, 0 warnings · N bytes total → …`. If any `⚠︎`
warnings or failures appear, stop and report all of them verbatim.

This rewrites `Exercises/Baked/*.stk` and `Exercises/Baked/catalog.json`; that is expected.

Then run and keep the output for the report:

```bash
cd /Users/karan/Developer/workout-app/Exercises/Baked && ls -l *.stk | awk '{print $5}' | sort -n | sed -n '1p;$p' && ls -l *.stk | awk '{s+=$5} END {print s}'
```

(prints smallest file bytes, largest file bytes, total bytes.)

Then run the tests again: `cd StickKit && swift test 2>&1 | tail -5` → all pass.

---

## Step 8 — Docs

### 8a. `README.md` (repo root)

Before (lines 6–8):

```
Animations aren't videos or models: each is a 1–3 KB `.stk` file of joint positions, drawn on the phone in real time
with Metal. The 71 bundled exercises take 175 KB together (variants like weighted or assisted pull-ups share
their base exercise's file).
```

After (fill in from the Step 7 numbers: `<min>` = smallest bytes ÷ 1024 rounded *down* to one decimal,
`<max>` = largest bytes ÷ 1024 rounded *up* to one decimal, `<total>` = total bytes ÷ 1024 rounded to the nearest
whole number; e.g. 412 / 1311 / 52 480 bytes → `0.4`, `1.3`, `51`):

```
Animations aren't videos or models: each is a <min>–<max> KB `.stk` file of joint positions (30 frames a second,
delta-coded and compressed), drawn on the phone in real time with Metal at up to 120 fps. The 71 bundled exercises
take <total> KB together (variants like weighted or assisted pull-ups share their base exercise's file).
```

### 8b. `Exercises/README.md`

Before (in `## Timeline`):

```
- `ease`: `inOut` (default), `in`, `out`, `linear`. To pass *through* a middle pose without stopping, ease
  `in` to it and `out` of it, with equal time either side.
- One key = a static hold (plank, wall sit); it's stored as a single frame.
```

After:

```
- `ease`: `inOut` (default; quintic, so a move gathers speed and settles without a jolt), `in`, `out`, `linear`.
  To pass *through* a middle pose without stopping, ease `in` to it and `out` of it, with equal time either side.
- One key = a static hold (plank, wall sit); it's stored as a single frame.
- The baker adds secondary motion on top of your keys, so don't key it by hand: the upper back, shoulder blades,
  arms placed with `arm`, and legs whose feet stay off the floor in every key trail the hips and torso by
  0.05–0.08 s, and the head rides a spring (it lags,
  overshoots a touch and settles). Hands placed with `hand` are never delayed. Frames are stored 30 times a second
  of rep; `samples` overrides that. Tuning lives in `StickKit/Sources/StickAuthoring/SecondaryMotion.swift`.
```

Also in `Exercises/README.md`, the first paragraph says `` `stick-bake` turns every definition into `Baked/<id>.stk` (1–3 KB) ``.
Replace `(1–3 KB)` with `(<min>–<max> KB)` using the same numbers as 8a.

---

## Step 9 — App build and tests

Run:

```bash
cd App && xcodebuild test -project Lift.xcodeproj -scheme Lift -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' 2>&1 | tail -40
```

Expect `** TEST SUCCEEDED **`. If it fails, report the failing tests and errors in full, and say whether the
failing file is one this spec touched. Do not edit App sources or App tests.

---

## Acceptance criteria

1. `cd StickKit && swift build` succeeds with no new warnings in the files this spec touched.
2. `cd StickKit && swift test` passes, including the 8 new tests and 1 renamed one:
   `framesPerSecondDropsInLowPower`, `writesCompressedVersion3`, `readsVersion2Files`,
   `rejectsFrameDataThatUnpacksToTheWrongSize`, `loopSeamIsAsSmoothAsTheRest` (all 71 ids),
   `defaultEaseStartsAndStopsWithoutAJolt`, `movingExercisesAreSampledThirtyTimesASecond`,
   `legsTrailTheHipsInAPullUp`, `headFollowsThroughWithoutFlopping`.
3. `swift run stick-bake` reports `71 baked, 0 failed, 0 warnings`; every `.stk` is under 2048 bytes; byte 4 of
   every baked `.stk` is `3`.
4. `plank.stk` is still 1 frame (`plankIsStoredAsOneFrame` passes).
5. `App/Config/Lift-Info.plist` contains `CADisableMinimumFrameDurationOnPhone` = true and nothing else changed in it.
6. App tests pass (`** TEST SUCCEEDED **`).
7. `git status` shows changes only in: `StickKit/Sources/StickAuthoring/{IK,Definition,Generator}.swift`,
   new `StickKit/Sources/StickAuthoring/SecondaryMotion.swift`, `StickKit/Sources/StickKit/{StickFormat,RenderPolicy}.swift`,
   `StickKit/Tests/StickKitTests/{StickFormatTests,RenderPolicyTests}.swift`, `App/project.yml`,
   `App/Config/Lift-Info.plist`, `Exercises/Baked/*`, `README.md`, `Exercises/README.md`, this spec — plus the
   owner's pre-existing changes listed under the standing rules, untouched.

## Report back

Files changed; every command run with its last lines of output; the Step 7 byte numbers; anything you deviated
from or couldn't do.

## Revision log

- Round 1 (Sonnet stopped at Step 6): leg delay produced bake warnings in `standing-calf-raise` (foot 1.0 cm out of
  reach) and `mountain-climber` (shin 1.8 cm through the floor). Fix: legs trail only when the ankle is above
  `freeFootHeight` (0.15 m) in every key pose, and the reach clamp limits the delayed foot to
  `max(reach, authored distance)` instead of skipping when the authored pose is near full reach.

---

## Round 1 review fixes (apply in order: R1–R6, then re-run Steps 6, 7, 9)

Astra finding 1 ("holds still frozen") is **declined** this round: authored pauses are tempo, out of scope
(Non-goals); the owner will decide. Findings 2–6 are fixed below.

### R1 — Bounded v3 decoder (`StickKit/Sources/StickKit/StickFormat.swift`)

Add `import Compression` as the first import line (above `import Foundation`).

Replace the whole `static func unpackFrames(...)` from Step 4g, i.e. this part:

```swift
    static func unpackFrames(_ packed: Data, frameCount: Int, pointCount: Int) throws -> [[SIMD3<Float>]] {
        guard let unpacked = try? (packed as NSData).decompressed(using: .zlib) else {
            throw StickFormatError.badFrameData
        }
        let raw = unpacked as Data
        guard raw.count == frameCount * pointCount * 6 else { throw StickFormatError.badFrameData }
        var r = ByteReader(raw)
```

with:

```swift
    static func unpackFrames(_ packed: Data, frameCount: Int, pointCount: Int) throws -> [[SIMD3<Float>]] {
        let expected = frameCount * pointCount * 6
        // DEFLATE can't expand data by more than about 1032:1, so a header claiming more is damaged. Checking first
        // means a bad file can't make us allocate a huge buffer.
        guard !packed.isEmpty, expected <= packed.count * 1032 else { throw StickFormatError.badFrameData }
        // One spare byte: if the stream fills it, the block holds more than the header says.
        var raw = Data(count: expected + 1)
        let written = raw.withUnsafeMutableBytes { output in
            packed.withUnsafeBytes { input in
                compression_decode_buffer(output.bindMemory(to: UInt8.self).baseAddress!, expected + 1,
                                          input.bindMemory(to: UInt8.self).baseAddress!, packed.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expected else { throw StickFormatError.badFrameData }
        raw.removeLast()
        var r = ByteReader(raw)
```

The rest of `unpackFrames` (the loops and the `return`) stays unchanged.

### R2 — Arms trail only when every key places them by angle (`SecondaryMotion.swift`)

Before:

```swift
        let arms = at(freeArmLag)
        for i in 0..<2 {
            // Only arms placed by angle swing freely. Hands on a bar, the floor or the chest stay on time.
            if case .fk = out.arms[i], case .fk = arms.arms[i] {
                out.arms[i] = arms.arms[i]
                out.elbowPoles[i] = arms.elbowPoles[i]
            }
        }
```

After:

```swift
        let arms = at(freeArmLag)
        for i in 0..<2 {
            // Only arms placed by angle in every key swing freely. Hands on a bar, the floor or the chest stay on
            // time, and so does an arm that switches between the two, or the delay would snap on and off mid-rep.
            let free = keys.allSatisfy { key in
                if case .fk = poses[key.pose]!.arms[i] { true } else { false }
            }
            if free {
                out.arms[i] = arms.arms[i]
                out.elbowPoles[i] = arms.elbowPoles[i]
            }
        }
```

Also update the type doc comment line in the same file:
Before: `///   a few hundredths of a second behind the hips and torso, so a move ripples through the body. Hands placed`
After:  `///   a few hundredths of a second behind the hips and torso, so a move ripples through the body. Legs only when`
and the next line
Before: `///   with \`hand\` (on a bar, the floor or the chest) are never delayed, so contacts stay put.`
After:  `///   their feet stay off the floor, arms only when every key places them by angle, so contacts stay put.`

### R3 — Warm the head spring up by time, not by a fixed two reps (`SecondaryMotion.swift`)

Before:

```swift
    /// Spring integration rate, and how many whole reps to run before recording so the loop is seamless.
    static let stepsPerSecond: Float = 240
    static let warmUpLoops = 2
```

After:

```swift
    /// Spring integration rate, and how long to run it before recording (at least two whole reps) so the loop is
    /// seamless: after 2 s the start-up wobble has decayed by e^(−0.6 · 2π · 2.5 · 2) ≈ 10⁻⁸.
    static let stepsPerSecond: Float = 240
    static let warmUpSeconds: Float = 2
```

In `springHead`, before:

```swift
        var heads = [Float](repeating: 0, count: times.count)
        for loop in 0...warmUpLoops {
```

After:

```swift
        var heads = [Float](repeating: 0, count: times.count)
        let warmUpLoops = max(2, Int((warmUpSeconds / duration).rounded(.up)))
        for loop in 0...warmUpLoops {
```

And in `springHead`'s doc comment replace `runs through a damped spring for \`warmUpLoops\` reps` with
`runs through a damped spring for at least \`warmUpSeconds\``.

### R4 — Reject durations and sample counts the file can't hold (`Generator.swift`)

Before:

```swift
        guard let duration = definition.duration, duration > 0 else { throw GeneratorError.invalid("duration must be set and above 0") }
```

After:

```swift
        guard let duration = definition.duration, duration > 0 else { throw GeneratorError.invalid("duration must be set and above 0") }
        // The file stores the duration in whole milliseconds and the frame count, both as u16.
        let milliseconds = (duration * 1000).rounded()
        guard milliseconds >= 1, milliseconds <= Float(UInt16.max) else {
            throw GeneratorError.invalid("duration must be between 0.001 and 65.535 seconds")
        }
        if let samples = definition.samples, !(1...Int(UInt16.max)).contains(samples) {
            throw GeneratorError.invalid("samples must be between 1 and \(UInt16.max)")
        }
```

And before:

```swift
        let sampleCount = max(definition.samples ?? SecondaryMotion.sampleCount(duration: duration), 1)
```

After:

```swift
        let sampleCount = definition.samples ?? SecondaryMotion.sampleCount(duration: duration)
```

### R5 — Tests (`StickKit/Tests/StickKitTests/StickFormatTests.swift`)

Change line 4 from `import StickKit` to `@testable import StickKit`.

In `struct StickFormatTests`, directly after the closing `}` of `rejectsFrameDataThatUnpacksToTheWrongSize()`, add:

```swift

    @Test func rejectsIncompleteOversizedAndImplausibleFrameBlocks() throws {
        let squat = try exercise("back-squat").animation
        let packed = StickAnimation.packFrames(squat.frames, pointCount: squat.pointCount)
        // Cut short: the stream ends before all the frames.
        #expect(throws: StickFormatError.badFrameData) {
            try StickAnimation.unpackFrames(packed.prefix(packed.count / 2), frameCount: squat.frames.count, pointCount: squat.pointCount)
        }
        // More data than the header says.
        #expect(throws: StickFormatError.badFrameData) {
            try StickAnimation.unpackFrames(packed, frameCount: squat.frames.count - 1, pointCount: squat.pointCount)
        }
        // A header no 3-byte DEFLATE stream could fill is refused before anything is allocated.
        #expect(throws: StickFormatError.badFrameData) {
            try StickAnimation.unpackFrames(Data([1, 2, 3]), frameCount: Int(UInt16.max), pointCount: 255)
        }
    }

    /// Written out by hand, so an encoder and decoder that share a mistake can't both pass.
    @Test func version3MatchesAHandBuiltFixture() throws {
        // Point 0's x wraps past ±32 767 mm between frames; every other value moves 3 mm a frame.
        func mm(_ f: Int, _ j: Int, _ a: Int) -> Int16 {
            if j == 0 && a == 0 { return [32000, -32000, 0][f] }
            return Int16(j * 10 + a * 1000 + f * 3)
        }
        let frames = (0..<3).map { f in
            (0..<19).map { j in SIMD3<Float>(Float(mm(f, j, 0)), Float(mm(f, j, 1)), Float(mm(f, j, 2))) / 1000 }
        }
        // Residuals, point-major, then axis, then frame: first value, then change, then change in speed.
        // −32000 − 32000 wraps to 1536; 0 − (2 × −32000 − 32000) wraps to 30464.
        var residuals: [Int16] = []
        for j in 0..<19 {
            for a in 0..<3 {
                residuals += j == 0 && a == 0 ? [32000, 1536, 30464] : [mm(0, j, a), 3, 0]
            }
        }
        let raw = Data(residuals.flatMap { r -> [UInt8] in
            let u = UInt16(bitPattern: r)
            return [UInt8(u & 0xFF), UInt8(u >> 8)]
        })
        // The encoder writes exactly these residuals …
        let packed = StickAnimation.packFrames(frames, pointCount: 19)
        #expect(try (packed as NSData).decompressed(using: .zlib) as Data == raw)
        // … and the decoder turns them back into the same millimetres.
        let compressed = try (raw as NSData).compressed(using: .zlib) as Data
        let decoded = try StickAnimation.unpackFrames(compressed, frameCount: 3, pointCount: 19)
        for f in 0..<3 {
            for j in 0..<19 {
                #expect(simd_distance(decoded[f][j], frames[f][j]) < 1e-6)
            }
        }
    }
```

In `struct GeneratorTests`, directly after the closing `}` of `extendsInheritsAndOverrides()`, add:

```swift

    @Test func durationsAndSampleCountsTheFileCantHoldAreErrors() throws {
        for bad in ["duration: 0.0004", "duration: 70", "duration: 1, samples: 0", "duration: 1, samples: 70000"] {
            let d = try definition("{ name: \"X\", \(bad), poses: { a: {} }, timeline: [{ at: 0, pose: \"a\" }] }")
            #expect(throws: GeneratorError.self) { try Generator.generate(d, id: "x") }
        }
    }

    /// An arm that switches between a hand target and an angle stays on time, so it can't snap.
    @Test func armsThatMixHandAndAngleKeysAreNotDelayed() throws {
        let d = try definition("""
        { name: "Mixed", duration: 1,
          poses: { a: { hand: { world: [0.3, 1.2, 0.3] } }, b: { arm: { dir: [0.1, -1, 0.2], bend: 30, toward: [0, 0, 1] } } },
          timeline: [{ at: 0, pose: "a" }, { at: 0.5, pose: "b" }] }
        """)
        let poses = try Generator.resolvePoses(d)
        let keys = try #require(d.timeline)
        for i in 0..<100 {
            let t = Float(i) / 100
            let delayed = Solver.solve(SecondaryMotion.layered(t, keys: keys, poses: poses, duration: 1)).pose
            let onTime = Solver.solve(Generator.paramsAt(t, keys: keys, poses: poses, duration: 1)).pose
            #expect(simd_distance(delayed[.wristL], onTime[.wristL]) < 1e-5)
        }
    }

    /// An arm placed by angle in every key does trail.
    @Test func armsPlacedByAngleInEveryKeyTrail() throws {
        let d = try definition("""
        { name: "Swing", duration: 1,
          poses: { a: { arm: { dir: [0.1, -1, 0], bend: 10, toward: [0, 0, 1] } }, b: { arm: { dir: [0.1, 0, 1], bend: 10, toward: [0, 1, 0] } } },
          timeline: [{ at: 0, pose: "a" }, { at: 0.5, pose: "b" }] }
        """)
        let poses = try Generator.resolvePoses(d)
        let keys = try #require(d.timeline)
        let gaps = (0..<100).map { i in
            let t = Float(i) / 100
            let delayed = Solver.solve(SecondaryMotion.layered(t, keys: keys, poses: poses, duration: 1)).pose
            let onTime = Solver.solve(Generator.paramsAt(t, keys: keys, poses: poses, duration: 1)).pose
            return simd_distance(delayed[.wristL], onTime[.wristL])
        }
        #expect(gaps.max()! > 0.01)
    }

    /// Even a very short rep gets a full warm-up, so the head's last frame flows into its first.
    @Test func headSpringIsPeriodicForShortReps() throws {
        let d = try definition("""
        { name: "Quick", duration: 0.05, samples: 5,
          poses: { a: { torso: 0 }, b: { torso: 60 } },
          timeline: [{ at: 0, pose: "a" }, { at: 0.025, pose: "b" }] }
        """)
        let poses = try Generator.resolvePoses(d)
        let keys = try #require(d.timeline)
        let times = (0..<5).map { Float($0) / 5 * 0.05 }
        let heads = SecondaryMotion.springHead(at: times, keys: keys, poses: poses, duration: 0.05)
        let seam = abs(heads[0] - heads[4])
        let largest = (0..<4).map { abs(heads[$0 + 1] - heads[$0]) }.max()!
        #expect(seam <= largest * 1.5 + 1e-4, "seam \(seam) vs largest step \(largest)")
    }
```

Run `cd StickKit && swift test 2>&1 | tail -30` → expect `Test run with 37 tests in 9 suites passed`.
If `headSpringIsPeriodicForShortReps`, `armsPlacedByAngleInEveryKeyTrail` or any other test fails, stop and report.

### R6 — Re-bake and re-verify

Re-run Step 7 (bake: expect `71 baked, 0 failed, 0 warnings`; report the three byte numbers), then if the README
numbers from Step 8 changed under the same rounding rules, update them; then Step 9 (app tests).
Also reflow the Step 8b bullet in `Exercises/README.md` so no line exceeds 120 characters and no line ends mid-
parenthesis awkwardly (wording unchanged).

---

## Round 2 review fixes (apply S1–S3, then re-run Steps 6, 7, 9)

### S1 — Warm the spring up in even steps, independent of the sample count (`SecondaryMotion.swift`)

Replace the whole body of `springHead` (everything between its opening `{` and closing `}`) with:

```swift
        func target(_ t: Float) -> (world: Float, torso: Float) {
            let p = layered(t, keys: keys, poses: poses, duration: duration)
            return (p.torso + p.spine + p.head, p.torso + p.spine)
        }
        let omega = 2 * Float.pi * headFrequency
        var angle = target(times[0]).world
        var velocity: Float = 0
        /// Runs the spring from `start` to `end` seconds (may pass `duration`; the timeline wraps).
        func advance(from start: Float, to end: Float) {
            let steps = max(Int(((end - start) * stepsPerSecond).rounded(.up)), 1)
            let h = (end - start) / Float(steps)
            for s in 1...steps {
                let pull = target(start + Float(s) * h).world
                velocity += (omega * omega * (pull - angle) - 2 * headDamping * omega * velocity) * h
                angle += velocity * h
            }
        }
        // Warm up over whole reps in even steps, however many samples there are, until the start-up wobble is gone.
        let warmUpLoops = max(2, Int((warmUpSeconds / duration).rounded(.up)))
        for _ in 0..<warmUpLoops {
            advance(from: times[0], to: times[0] + duration)
        }
        // Then record one rep, stepping from sample to sample.
        var heads = [Float](repeating: 0, count: times.count)
        for k in times.indices {
            let goal = target(times[k])
            let trail = min(max(angle - goal.world, -headMaxLag), headMaxLag)
            heads[k] = goal.world + trail - goal.torso
            if k + 1 < times.count { advance(from: times[k], to: times[k + 1]) }
        }
        return heads
```

The function signature and its doc comment stay as they are.

### S2 — Make the mixed-arm test catch the old bug (`StickFormatTests.swift`, `armsThatMixHandAndAngleKeysAreNotDelayed`)

Before:

```swift
        let d = try definition("""
        { name: "Mixed", duration: 1,
          poses: { a: { hand: { world: [0.3, 1.2, 0.3] } }, b: { arm: { dir: [0.1, -1, 0.2], bend: 30, toward: [0, 0, 1] } } },
          timeline: [{ at: 0, pose: "a" }, { at: 0.5, pose: "b" }] }
        """)
```

After:

```swift
        // b → c is angle to angle (0.3–0.7 s), so a delay that only checked the two neighbouring keys would kick in
        // there and snap at both ends.
        let d = try definition("""
        { name: "Mixed", duration: 1,
          poses: { a: { hand: { world: [0.3, 1.2, 0.3] } },
                   b: { arm: { dir: [0.1, -1, 0.2], bend: 30, toward: [0, 0, 1] } },
                   c: { arm: { dir: [0.1, 0, 1], bend: 10, toward: [0, 1, 0] } } },
          timeline: [{ at: 0, pose: "a" }, { at: 0.3, pose: "b" }, { at: 0.7, pose: "c" }] }
        """)
```

The rest of the test is unchanged.

### S3 — Make the short-rep test catch a too-short warm-up (`StickFormatTests.swift`, `headSpringIsPeriodicForShortReps`)

Before:

```swift
          poses: { a: { torso: 0 }, b: { torso: 60 } },
```

After:

```swift
          poses: { a: { torso: 0 }, b: { torso: 6 } },
```

And before (the last two lines of the test):

```swift
        let largest = (0..<4).map { abs(heads[$0 + 1] - heads[$0]) }.max()!
        #expect(seam <= largest * 1.5 + 1e-4, "seam \(seam) vs largest step \(largest)")
```

After:

```swift
        let largest = (0..<4).map { abs(heads[$0 + 1] - heads[$0]) }.max()!
        #expect(seam <= largest * 1.5 + 1e-4, "seam \(seam) vs largest step \(largest)")
        // A 2.5 Hz spring can't follow a 20 Hz swing between 0° and 6°: once settled it sits near the middle
        // (3.04° at the first sample; a two-rep warm-up would still be at 1.95°). The torso is at 0° there.
        #expect(abs(heads[0] - 3 * .pi / 180) < 0.25 * .pi / 180, "head starts at \(heads[0] * 180 / .pi)°")
```

Run `cd StickKit && swift test 2>&1 | tail -30` → expect `Test run with 37 tests in 9 suites passed`.
Then re-run Step 7 (expect 0 warnings; report byte numbers; update READMEs only if the rounded numbers change) and
Step 9 (app tests).

---

## Round 3 review fixes (owner approved; apply T1–T4, then re-run Steps 6, 7, 9)

Both findings are about the head spring: warm-up and recording integrated on different step sizes (seam jump with
very many samples), and a rep shorter than one 1/240 s step never sampled its middle key. Fix: one even grid,
shared by warm-up and recording, fine enough to see every key; record the grid, then interpolate at each frame
time. The lead simulated it: 0.5 s rep with 1000 samples, seam 0.058° vs largest step 0.066° (was 0.648°); 0.004 s
rep starts at 3.00°; existing 0.05 s test still 3.04°; a normal 3 s rep's seam 0.06° vs largest step 1.26°.

### T1 — Constant (`StickKit/Sources/StickAuthoring/SecondaryMotion.swift`)

Directly after the line `    static let warmUpSeconds: Float = 2`, add:

```swift
    /// The spring's step is also at most this fraction of the shortest gap between keys (counting the wrap from the
    /// last key to the first), so even a very short rep is sampled at every key.
    static let stepsPerShortestGap: Float = 4
```

### T2 — `springHead` on one shared grid (same file)

Replace the whole body of `springHead` (everything between its opening `{` and closing `}`) with:

```swift
        func target(_ t: Float) -> (world: Float, torso: Float) {
            let p = layered(t, keys: keys, poses: poses, duration: duration)
            return (p.torso + p.spine + p.head, p.torso + p.spine)
        }
        // One even grid for warm-up and recording, so every rep is integrated the same way and the loop closes.
        let gaps = zip(keys, keys.dropFirst()).map { $1.at - $0.at } + [duration - keys[keys.count - 1].at + keys[0].at]
        let steps = max(Int((duration * stepsPerSecond).rounded(.up)),
                        Int((stepsPerShortestGap * duration / gaps.min()!).rounded(.up)), 2)
        let h = duration / Float(steps)
        let start = times[0]
        let omega = 2 * Float.pi * headFrequency
        var angle = target(start).world
        var velocity: Float = 0
        func step(to t: Float) {
            let pull = target(t).world
            velocity += (omega * omega * (pull - angle) - 2 * headDamping * omega * velocity) * h
            angle += velocity * h
        }
        let warmUpLoops = max(2, Int((warmUpSeconds / duration).rounded(.up)))
        for _ in 0..<warmUpLoops {
            for s in 1...steps { step(to: start + Float(s) * h) }
        }
        // Record the world pitch at every grid point of one more rep, both ends included …
        var grid = [angle]
        for s in 1...steps {
            step(to: start + Float(s) * h)
            grid.append(angle)
        }
        // … and read it off at each frame time.
        return times.map { t in
            let x = (t - start) / h
            let i = min(Int(x), steps - 1)
            let world = grid[i] + (grid[i + 1] - grid[i]) * (x - Float(i))
            let goal = target(t)
            let trail = min(max(world - goal.world, -headMaxLag), headMaxLag)
            return goal.world + trail - goal.torso
        }
```

The signature and doc comment stay as they are.

### T3 — Keys at least 1 ms apart (`StickKit/Sources/StickAuthoring/Generator.swift`)

Before:

```swift
        guard keys[0].at >= 0, keys[keys.count - 1].at < duration else {
            throw GeneratorError.invalid("timeline keys must be within 0 ..< duration (\(duration))")
        }
```

After:

```swift
        guard keys[0].at >= 0, keys[keys.count - 1].at < duration else {
            throw GeneratorError.invalid("timeline keys must be within 0 ..< duration (\(duration))")
        }
        // Keys closer than a millisecond are a typo, and would make the head spring take absurdly small steps.
        let gaps = zip(keys, keys.dropFirst()).map { $1.at - $0.at } + [duration - keys[keys.count - 1].at + keys[0].at]
        if keys.count > 1, gaps.min()! < 0.000_999 {
            throw GeneratorError.invalid("timeline keys must be at least 0.001 s apart, counting the wrap from the last key to the first")
        }
```

### T4 — Tests (`StickKit/Tests/StickKitTests/StickFormatTests.swift`, `struct GeneratorTests`)

Directly after the closing `}` of `headSpringIsPeriodicForShortReps()`, add:

```swift

    /// A thousand frames in half a second: warm-up and recording share one grid, so the head still closes the loop.
    @Test func headSpringLoopsSmoothlyWithManySamples() throws {
        let d = try definition("""
        { name: "Dense", duration: 0.5, samples: 1000,
          poses: { a: { head: 0 }, b: { head: 20 } },
          timeline: [{ at: 0, pose: "a" }, { at: 0.25, pose: "b" }] }
        """)
        let poses = try Generator.resolvePoses(d)
        let keys = try #require(d.timeline)
        let times = (0..<1000).map { Float($0) / 1000 * 0.5 }
        let heads = SecondaryMotion.springHead(at: times, keys: keys, poses: poses, duration: 0.5)
        let seam = abs(heads[0] - heads[999])
        let largest = (0..<999).map { abs(heads[$0 + 1] - heads[$0]) }.max()!
        #expect(seam <= largest * 1.5 + 1e-4, "seam \(seam) vs largest step \(largest)")
    }

    /// A rep shorter than one 1/240 s step is still sampled at every key, so the spring settles mid-swing.
    @Test func headSpringSeesEveryKeyInAVeryShortRep() throws {
        let d = try definition("""
        { name: "Blink", duration: 0.004, samples: 4,
          poses: { a: { torso: 0 }, b: { torso: 6 } },
          timeline: [{ at: 0, pose: "a" }, { at: 0.002, pose: "b" }] }
        """)
        let poses = try Generator.resolvePoses(d)
        let keys = try #require(d.timeline)
        let times = (0..<4).map { Float($0) / 4 * 0.004 }
        let heads = SecondaryMotion.springHead(at: times, keys: keys, poses: poses, duration: 0.004)
        #expect(abs(heads[0] - 3 * .pi / 180) < 0.25 * .pi / 180, "head starts at \(heads[0] * 180 / .pi)°")
    }

    @Test func keysCloserThanAMillisecondAreErrors() throws {
        let crowded = try definition("""
        { name: "X", duration: 1, poses: { a: {}, b: { torso: 10 } }, timeline: [{ at: 0, pose: "a" }, { at: 0.0005, pose: "b" }] }
        """)
        #expect(throws: GeneratorError.self) { try Generator.generate(crowded, id: "x") }
        let wrapped = try definition("""
        { name: "X", duration: 1, poses: { a: {}, b: { torso: 10 } }, timeline: [{ at: 0, pose: "a" }, { at: 0.9995, pose: "b" }] }
        """)
        #expect(throws: GeneratorError.self) { try Generator.generate(wrapped, id: "x") }
    }
```

Run `cd StickKit && swift build`, then `swift test 2>&1 | tail -30` → expect `Test run with 40 tests in 9 suites passed`.
Then re-run Step 7 (expect `71 baked, 0 failed, 0 warnings`; report byte numbers; update READMEs only if the rounded
numbers change) and Step 9 (app tests).

---

## Fix review round 1 (apply U1–U3, then re-run Steps 6, 7, 9)

Finding 1 (a NaN key time crashes the bake) is fixed below. Finding 2 (the 1 ms boundary is inexact because times
are `Float`) is **declined**: the rule only bounds the spring's grid size, so its exact edge doesn't matter. U2 makes
the comment say so.

### U1 — Reject non-finite key times (`StickKit/Sources/StickAuthoring/Generator.swift`)

Before:

```swift
        guard !keys.isEmpty else { throw GeneratorError.invalid("timeline is empty") }
        for (a, b) in zip(keys, keys.dropFirst()) where b.at <= a.at {
```

After:

```swift
        guard !keys.isEmpty else { throw GeneratorError.invalid("timeline is empty") }
        // JSON5 allows NaN and Infinity, which would slip past every comparison below.
        guard keys.allSatisfy({ $0.at.isFinite }) else { throw GeneratorError.invalid("timeline times must be finite numbers") }
        for (a, b) in zip(keys, keys.dropFirst()) where b.at <= a.at {
```

### U2 — Comment on the gap rule (same file)

Before:

```swift
        // Keys closer than a millisecond are a typo, and would make the head spring take absurdly small steps.
```

After:

```swift
        // Keys closer than a millisecond are a typo, and would make the head spring take absurdly small steps. The
        // bound only needs to be roughly right, so Float rounding at its edge doesn't matter.
```

### U3 — Test (`StickKit/Tests/StickKitTests/StickFormatTests.swift`, `struct GeneratorTests`)

Directly after the closing `}` of `keysCloserThanAMillisecondAreErrors()`, add:

```swift

    @Test func nonFiniteKeyTimesAreErrors() throws {
        let d = try definition("""
        { name: "X", duration: 1, poses: { a: {}, b: { torso: 10 } },
          timeline: [{ at: 0, pose: "a" }, { at: NaN, pose: "b" }, { at: 0.5, pose: "a" }] }
        """)
        #expect(throws: GeneratorError.self) { try Generator.generate(d, id: "x") }
    }
```

If decoding that JSON throws instead (the decoder rejects `NaN`), stop and report: the test would then need
`#expect(throws:)` around the decode instead, and the lead will decide.

Run `swift build`, `swift test` → expect `Test run with 41 tests in 9 suites passed`, then Steps 7 and 9.
