import simd
import StickKit

/// Torso axes for a given pitch. `x` is the figure's left.
struct TorsoFrame {
    let x = SIMD3<Float>(1, 0, 0)
    let up: SIMD3<Float>
    let forward: SIMD3<Float>

    init(pitch: Float) {
        up = [0, cos(pitch), sin(pitch)]
        forward = [0, -sin(pitch), cos(pitch)]
    }

    /// Torso-space [out, up, forward] → world direction.
    func world(_ v: SIMD3<Float>) -> SIMD3<Float> {
        x * v.x + up * v.y + forward * v.z
    }
}

private func mirror(_ v: SIMD3<Float>) -> SIMD3<Float> { [-v.x, v.y, v.z] }

/// How one arm is placed. Torso-space vectors are already signed for their side.
enum ArmTarget: Sendable {
    case world(SIMD3<Float>)
    case chest(SIMD3<Float>)
    case fk(dir: SIMD3<Float>, bend: Float, toward: SIMD3<Float>)

    var mirrored: ArmTarget {
        switch self {
        case let .world(v): .world(mirror(v))
        case let .chest(v): .chest(mirror(v))
        case let .fk(dir, bend, toward): .fk(dir: mirror(dir), bend: bend, toward: mirror(toward))
        }
    }
}

/// A fully specified pose, ready to solve or blend. Index 0 is left, 1 is right. Angles in radians.
struct PoseParams: Sendable {
    var hips: SIMD3<Float>
    var torso: Float
    /// Extra forward bend of the upper back over the lower back, at the spine joint (a crunch's curl).
    var spine: Float = 0
    var head: Float
    /// Each shoulder blade's move from rest: x up (a shrug; negative pulls down), y forward
    /// (spreading the blades, as at the top of a push-up; negative squeezes them together). Metres.
    var scapulae: [SIMD2<Float>] = [.zero, .zero]
    var ankles: [SIMD3<Float>]
    var toes: [SIMD3<Float>]
    var kneePoles: [SIMD3<Float>]
    var arms: [ArmTarget]
    var elbowPoles: [SIMD3<Float>]

    /// Blends two poses. Hand targets blend in their own space (so a hand on the back follows the torso);
    /// if the two keys use different kinds of target the wrists blend in world space.
    static func mix(_ a: PoseParams, _ b: PoseParams, _ t: Float) -> PoseParams {
        func m(_ x: SIMD3<Float>, _ y: SIMD3<Float>) -> SIMD3<Float> { x + (y - x) * t }
        var out = a
        out.hips = m(a.hips, b.hips)
        out.torso = StickAuthoring.mix(a.torso, b.torso, t)
        out.spine = StickAuthoring.mix(a.spine, b.spine, t)
        out.head = StickAuthoring.mix(a.head, b.head, t)
        for i in 0..<2 {
            out.scapulae[i] = a.scapulae[i] + (b.scapulae[i] - a.scapulae[i]) * t
            out.ankles[i] = m(a.ankles[i], b.ankles[i])
            out.toes[i] = m(a.toes[i], b.toes[i])
            out.kneePoles[i] = m(a.kneePoles[i], b.kneePoles[i])
            out.elbowPoles[i] = m(a.elbowPoles[i], b.elbowPoles[i])
            switch (a.arms[i], b.arms[i]) {
            case let (.world(x), .world(y)):
                out.arms[i] = .world(m(x, y))
            case let (.chest(x), .chest(y)):
                out.arms[i] = .chest(m(x, y))
            case let (.fk(d1, b1, w1), .fk(d2, b2, w2)):
                out.arms[i] = .fk(dir: m(simd_normalize(d1), simd_normalize(d2)), bend: StickAuthoring.mix(b1, b2, t),
                                  toward: m(simd_normalize(w1), simd_normalize(w2)))
            default:
                let wrist = i == 0 ? Joint.wristL : .wristR
                out.arms[i] = .world(m(Solver.solve(a).pose[wrist], Solver.solve(b).pose[wrist]))
            }
        }
        return out
    }
}

/// Accumulates `PoseSpec`s (through `extends`) on top of a neutral standing pose.
struct PoseState {
    var hips: SIMD3<Float> = [0, 0.925, 0]
    var torso: Float = 2
    var spine: Float = 0
    var head: Float = 0
    var scapula: SIMD2<Float> = .zero
    var scapulaR: SIMD2<Float>?
    var ankle: SIMD3<Float> = [0.125, 0.08, 0]
    var toe: SIMD3<Float>?
    var ankleR: SIMD3<Float>?
    var toeR: SIMD3<Float>?
    var knees: SIMD3<Float> = [0.15, 0, 1]
    var arm: ArmTarget = .fk(dir: [0.15, -1, -0.02], bend: 10 * .pi / 180, toward: [0, 0, 1])
    var armR: ArmTarget?
    var elbows: SIMD3<Float> = [0.3, -1, -0.4]

    mutating func apply(_ s: PoseSpec, name: String) throws {
        if let v = s.hips { hips = v.value }
        if let v = s.torso { torso = v }
        if let v = s.spine { spine = v }
        if let v = s.scapula { scapula = try Self.scapula(v, pose: name) }
        if let v = s.scapulaR { scapulaR = try Self.scapula(v, pose: name) }
        if let v = s.head { head = v }
        if let v = s.ankle { ankle = v.value; toe = nil }
        if let v = s.toe { toe = v.value }
        if let v = s.ankleR { ankleR = v.value; toeR = nil }
        if let v = s.toeR { toeR = v.value }
        if let v = s.knees { knees = v.value }
        if let v = s.elbows { elbows = v.value }
        if let a = try Self.arm(hand: s.hand, arm: s.arm, pose: name, side: "") { arm = a }
        if let a = try Self.arm(hand: s.handR, arm: s.armR, pose: name, side: "R") { armR = a }
    }

    private static func arm(hand: HandSpec?, arm: ArmSpec?, pose: String, side: String) throws -> ArmTarget? {
        switch (hand, arm) {
        case (nil, nil):
            return nil
        case (.some, .some):
            throw GeneratorError.invalid("pose \"\(pose)\" sets both hand\(side) and arm\(side); use one")
        case let (hand?, nil):
            switch (hand.world, hand.chest) {
            case let (w?, nil): return .world(w.value)
            case let (nil, c?): return .chest(c.value)
            default: throw GeneratorError.invalid("pose \"\(pose)\": hand\(side) needs exactly one of world or chest")
            }
        case let (nil, arm?):
            return .fk(dir: arm.dir.value, bend: arm.bend * .pi / 180, toward: arm.toward?.value ?? [0, 0, 1])
        }
    }

    private static func scapula(_ v: [Float], pose: String) throws -> SIMD2<Float> {
        guard v.count == 2 else { throw GeneratorError.invalid("pose \"\(pose)\": scapula is [up, forward] in metres") }
        guard (-0.03...0.07).contains(v[0]), (-0.05...0.06).contains(v[1]) else {
            throw GeneratorError.invalid("pose \"\(pose)\": scapula \(v) is beyond what shoulder blades can move (up -0.03…0.07, forward -0.05…0.06)")
        }
        return SIMD2(v[0], v[1])
    }

    static func defaultToe(ankle: SIMD3<Float>, sign: Float) -> SIMD3<Float> {
        ankle + simd_normalize(SIMD3<Float>(sign * 0.04, -0.04, 0.13)) * Body.foot
    }

    var params: PoseParams {
        let ankleRight = ankleR ?? mirror(ankle)
        let toeLeft = toe ?? Self.defaultToe(ankle: ankle, sign: 1)
        let toeRight: SIMD3<Float>
        if let toeR {
            toeRight = toeR
        } else if ankleR == nil {
            toeRight = mirror(toeLeft)
        } else {
            toeRight = Self.defaultToe(ankle: ankleRight, sign: -1)
        }
        return PoseParams(
            hips: hips,
            torso: torso * .pi / 180,
            spine: spine * .pi / 180,
            head: head * .pi / 180,
            scapulae: [scapula, scapulaR ?? scapula],
            ankles: [ankle, ankleRight],
            toes: [toeLeft, toeRight],
            kneePoles: [knees, mirror(knees)],
            arms: [arm, armR ?? arm.mirrored],
            elbowPoles: [elbows, mirror(elbows)]
        )
    }
}

/// Places every joint for a `PoseParams`: torso by forward kinematics,
/// legs by two-bone IK onto the ankle targets, arms by IK or by angles.
enum Solver {
    struct Result {
        var pose: Pose
        /// Limbs that couldn't reach their target, and by how much (metres).
        var shortfalls: [(String, Float)]
    }

    static func solve(_ p: PoseParams) -> Result {
        // The lower back pitches by `torso`; the upper back (and everything on it) bends a further `spine`.
        let lower = TorsoFrame(pitch: p.torso)
        let frame = TorsoFrame(pitch: p.torso + p.spine)
        var joints = [SIMD3<Float>](repeating: .zero, count: Joint.allCases.count)
        func set(_ j: Joint, _ v: SIMD3<Float>) { joints[j.rawValue] = v }
        var shortfalls: [(String, Float)] = []

        let pelvis = p.hips + lower.up * Body.pelvisAboveHips
        let spine = pelvis + lower.up * (Body.pelvisToChest * Joint.spineFraction)
        let chest = spine + frame.up * (Body.pelvisToChest * (1 - Joint.spineFraction))
        let neck = chest + frame.up * Body.chestToNeck
        set(.pelvis, pelvis)
        set(.spine, spine)
        set(.chest, chest)
        set(.neck, neck)
        set(.head, neck + TorsoFrame(pitch: p.torso + p.spine + p.head).up * Body.neckToHead)

        let legs: [(Joint, Joint, Joint, Joint)] = [(.hipL, .kneeL, .ankleL, .toeL), (.hipR, .kneeR, .ankleR, .toeR)]
        let arms: [(Joint, Joint, Joint)] = [(.shoulderL, .elbowL, .wristL), (.shoulderR, .elbowR, .wristR)]

        for (i, sign) in [(0, Float(1)), (1, Float(-1))] {
            let sideName = i == 0 ? "left" : "right"

            let (hipJ, kneeJ, ankleJ, toeJ) = legs[i]
            let hip = p.hips + [sign * Body.hipHalfWidth, 0, 0]
            let target = p.ankles[i]
            let knee = IK.twoBone(root: hip, target: target, upper: Body.thigh, lower: Body.shin, pole: p.kneePoles[i])
            let ankle = knee + simd_normalize(target - knee) * Body.shin
            let miss = simd_distance(ankle, target)
            if miss > 0.005 { shortfalls.append(("\(sideName) foot", miss)) }
            set(hipJ, hip)
            set(kneeJ, knee)
            set(ankleJ, ankle)
            set(toeJ, p.toes[i] + (ankle - target))

            let (shoulderJ, elbowJ, wristJ) = arms[i]
            // Shoulder blades glide over the rib cage: up and down, and forward around it (which also
            // brings the shoulder in a little) or back together.
            let blade = p.scapulae[i]
            let width = Body.shoulderHalfWidth - 0.3 * max(blade.y, 0)
            let shoulder = chest + frame.up * (Body.chestToShoulders + blade.x) + frame.x * (sign * width) + frame.forward * blade.y
            set(shoulderJ, shoulder)
            switch p.arms[i] {
            case let .fk(dir, bend, toward):
                let upper = simd_normalize(frame.world(dir))
                let elbow = shoulder + upper * Body.upperArm
                var swing = frame.world(toward)
                swing -= upper * simd_dot(swing, upper)
                if simd_length(swing) < 1e-4 { swing = frame.forward - upper * simd_dot(frame.forward, upper) }
                let forearm = upper * cos(bend) + simd_normalize(swing) * sin(bend)
                set(elbowJ, elbow)
                set(wristJ, elbow + forearm * Body.forearm)
            case .world, .chest:
                let target: SIMD3<Float>
                switch p.arms[i] {
                case let .world(w): target = w
                case let .chest(c): target = chest + frame.world(c)
                default: fatalError("unreachable")
                }
                let elbow = IK.twoBone(root: shoulder, target: target, upper: Body.upperArm, lower: Body.forearm,
                                       pole: frame.world(p.elbowPoles[i]))
                let wrist = elbow + simd_normalize(target - elbow) * Body.forearm
                let miss = simd_distance(wrist, target)
                if miss > 0.005 { shortfalls.append(("\(sideName) hand", miss)) }
                set(elbowJ, elbow)
                set(wristJ, wrist)
            }
        }
        return Result(pose: Pose(points: joints), shortfalls: shortfalls)
    }
}
