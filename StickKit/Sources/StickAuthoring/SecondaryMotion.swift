import simd
import StickKit

/// Bake-time motion layer: turns a timeline of key poses into movement that reads as a body rather than
/// one rigid blend. Without it every joint starts, peaks and stops on the same frame, and holds are frozen.
///
/// - Overlapping action: the upper back, shoulder blades, legs and free-swinging arms each follow the timeline
///   a few hundredths of a second behind the hips and torso, so a move ripples through the body. Legs only when
///   their feet stay off the floor, arms only when every key places them by angle, so contacts stay put.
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
    /// Spring integration rate, and how long to run it before recording (at least two whole reps) so the loop is
    /// seamless: after 2 s the start-up wobble has decayed by e^(−0.6 · 2π · 2.5 · 2) ≈ 10⁻⁸.
    static let stepsPerSecond: Float = 240
    static let warmUpSeconds: Float = 2
    /// The spring's step is also at most this fraction of the shortest gap between keys (counting the wrap from the
    /// last key to the first), so even a very short rep is sampled at every key.
    static let stepsPerShortestGap: Float = 4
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
        return out
    }

    /// The head's pitch (relative to the upper torso, like `PoseParams.head`) at each of `times`. Its world pitch
    /// runs through a damped spring for at least `warmUpSeconds`, then the next rep is recorded, so the last frame
    /// flows into the first. `times` must be increasing and within 0 ..< duration.
    static func springHead(at times: [Float], keys: [KeySpec], poses: [String: PoseParams], duration: Float) -> [Float] {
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
    }
}
