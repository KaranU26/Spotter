import simd

/// The 19 points a figure is made of. "L" is the figure's own left, which is +X
/// because the figure faces +Z.
public enum Joint: Int, CaseIterable, Sendable {
    case head, neck, chest, pelvis
    case shoulderL, elbowL, wristL
    case shoulderR, elbowR, wristR
    case hipL, kneeL, ankleL, toeL
    case hipR, kneeR, ankleR, toeR
    /// Mid-back, between the pelvis and the chest: the lower back bends below it, the upper back above it.
    case spine

    /// How far up the pelvis→chest line the spine joint sits when the back is straight.
    public static let spineFraction: Float = 0.42

    /// Same joint on the other side, or itself for centre-line joints.
    public var mirror: Joint {
        switch self {
        case .shoulderL: .shoulderR
        case .elbowL: .elbowR
        case .wristL: .wristR
        case .shoulderR: .shoulderL
        case .elbowR: .elbowL
        case .wristR: .wristL
        case .hipL: .hipR
        case .kneeL: .kneeR
        case .ankleL: .ankleR
        case .toeL: .toeR
        case .hipR: .hipL
        case .kneeR: .kneeL
        case .ankleR: .ankleL
        case .toeR: .toeL
        default: self
        }
    }
}

/// Where every joint is at one instant. This is what an animation file will store per frame.
public struct Pose: Sendable {
    public var points: [SIMD3<Float>]

    public init(points: [SIMD3<Float>]) {
        precondition(points.count == Joint.allCases.count)
        self.points = points
    }

    public subscript(_ j: Joint) -> SIMD3<Float> {
        get { points[j.rawValue] }
        set { points[j.rawValue] = newValue }
    }

    /// Builds a left-right symmetric pose: give the centre joints and the left side;
    /// the right side is the left mirrored across X = 0.
    public static func symmetric(_ joints: [Joint: SIMD3<Float>]) -> Pose {
        var points = [SIMD3<Float>](repeating: .zero, count: Joint.allCases.count)
        for (joint, p) in joints {
            points[joint.rawValue] = p
            if joint.mirror != joint {
                points[joint.mirror.rawValue] = [-p.x, p.y, p.z]
            }
        }
        if joints[.spine] == nil, let pelvis = joints[.pelvis], let chest = joints[.chest] {
            points[Joint.spine.rawValue] = pelvis + (chest - pelvis) * Joint.spineFraction
        }
        return Pose(points: points)
    }
}

/// A rounded limb drawn between two joints, `radius` at `from` narrowing to `radiusTo` at `to`.
public struct Bone: Sendable {
    public var from: Joint
    public var to: Joint
    public var radius: Float
    public var radiusTo: Float
    public var color: SIMD4<Float>

    public init(from: Joint, to: Joint, radius: Float, radiusTo: Float? = nil, color: SIMD4<Float>) {
        self.from = from
        self.to = to
        self.radius = radius
        self.radiusTo = radiusTo ?? radius
        self.color = color
    }
}

/// Turns a pose into shapes. Proportions here are what make every exercise look consistent.
///
/// The figure is a neutral mannequin built from as few smooth pieces as possible:
/// one oval torso, tapered limbs whose radii match where they meet (so knees and elbows
/// blend instead of stepping), mitten hands that continue the forearm, and an egg-shaped head.
public enum Stickman {
    // Torso: oval, wider than deep, a little narrower at the waist.
    static let torsoWidth: Float = 0.165
    static let torsoDepth: Float = 0.14
    static let torsoTaper: Float = 0.92
    /// The torso's top end sits this far above the chest joint so the shoulders join the arms without a gap.
    static let torsoAboveChest: Float = 0.03
    /// Older poses rest the back 0.15 behind the spine line (benches, pads, walls); keep the back there.
    static let backContact: Float = 0.15

    static let headWidth: Float = 0.115
    static let headDepth: Float = 0.122
    static let handLength: Float = 0.075

    // Radii along each limb, matching at the joints.
    static let shoulder: Float = 0.064, elbow: Float = 0.051, wrist: Float = 0.043, fingertips: Float = 0.039
    static let hip: Float = 0.094, knee: Float = 0.068, ankle: Float = 0.050, toe: Float = 0.044

    public static let bones: [Bone] = {
        let body = Palette.body
        var bones: [Bone] = [Bone(from: .neck, to: .head, radius: 0.05, radiusTo: 0.045, color: body)]
        for side in [(Joint.shoulderL, Joint.elbowL, Joint.wristL), (.shoulderR, .elbowR, .wristR)] {
            bones.append(Bone(from: side.0, to: side.1, radius: shoulder, radiusTo: elbow, color: body))
            bones.append(Bone(from: side.1, to: side.2, radius: elbow, radiusTo: wrist, color: body))
        }
        for side in [(Joint.hipL, Joint.kneeL, Joint.ankleL, Joint.toeL), (.hipR, .kneeR, .ankleR, .toeR)] {
            bones.append(Bone(from: side.0, to: side.1, radius: hip, radiusTo: knee, color: body))
            bones.append(Bone(from: side.1, to: side.2, radius: knee, radiusTo: ankle, color: body))
            bones.append(Bone(from: side.2, to: side.3, radius: ankle, radiusTo: toe, color: body))
        }
        return bones
    }()

    /// Bones plus a stand-in for the torso, for checks like "does anything go through the floor".
    public static let collisionBones: [Bone] = bones + [
        Bone(from: .pelvis, to: .chest, radius: torsoDepth * torsoTaper, radiusTo: torsoDepth, color: Palette.body),
    ]

    /// Outline weight for muscles: a fine crease, not an ink line.
    static let crease: Float = 0.7

    public static func shapes(for pose: Pose) -> [Shape] {
        Anatomy(pose).shapes.map { var s = $0; s.isFigure = true; return s }
    }
}

/// An athletic figure sculpted over the 18-joint skeleton: a slim base body (torso core and tapered
/// limbs, drawn with full outlines for a clean silhouette) with ellipsoid muscles on top
/// (drawn with fine creases). Each muscle sits in a frame that follows its bone and the way the
/// joint bends, so biceps stay on the front of the arm and calves on the back of the shin in any pose.
struct Anatomy {
    let pose: Pose
    /// Torso frame: x to the figure's left, y up the spine, z forward. Origin at the pelvis joint.
    let x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>

    init(_ pose: Pose) {
        self.pose = pose
        var up = pose[.chest] - pose[.pelvis]
        up = simd_length(up) > 1e-5 ? simd_normalize(up) : [0, 1, 0]
        var side = pose[.hipL] - pose[.hipR]
        side -= up * simd_dot(side, up)
        side = simd_length(side) > 1e-5 ? simd_normalize(side) : [1, 0, 0]
        x = side
        y = up
        z = simd_cross(side, up)
    }

    var torsoFrame: simd_float3x3 { simd_float3x3(columns: (x, y, z)) }

    /// A point in the torso frame.
    func t(_ px: Float, _ py: Float, _ pz: Float) -> SIMD3<Float> {
        pose[.pelvis] + x * px + y * py + z * pz
    }

    static let skin = Palette.body
    static var muscle: SIMD4<Float> { SIMD4(Palette.body.x, Palette.body.y, Palette.body.z, Stickman.crease) }

    func muscle(_ c: SIMD3<Float>, _ frame: simd_float3x3, _ r: SIMD3<Float>, _ tag: MuscleTag,
                color: SIMD4<Float> = Anatomy.muscle) -> Shape {
        var shape = Shape.ellipsoid(c, frame: frame, radii: r, color: color)
        shape.tag = tag
        return shape
    }

    /// Torso muscle; mirrored for sides by passing ±x.
    func torsoMuscle(_ px: Float, _ py: Float, _ pz: Float, _ r: SIMD3<Float>, _ tag: MuscleTag,
                     color: SIMD4<Float> = Anatomy.muscle) -> Shape {
        muscle(t(px, py, pz), torsoFrame, r, tag, color: color)
    }

    static var shortsLine: SIMD4<Float> { SIMD4(Palette.shorts.x, Palette.shorts.y, Palette.shorts.z, 1) }

    /// Frame along `axis` with z facing `front` as closely as possible.
    static func frame(axis: SIMD3<Float>, front: SIMD3<Float>, fallback: SIMD3<Float>) -> simd_float3x3 {
        let yy = simd_length(axis) > 1e-5 ? simd_normalize(axis) : SIMD3<Float>(0, -1, 0)
        var zz = front - yy * simd_dot(front, yy)
        if simd_length(zz) < 1e-3 { zz = fallback - yy * simd_dot(fallback, yy) }
        if simd_length(zz) < 1e-3 { zz = simd_cross(yy, [1, 0, 0]) }
        zz = simd_normalize(zz)
        return simd_float3x3(columns: (simd_cross(yy, zz), yy, zz))
    }

    /// Blends towards `bend` as the joint bends, else `fallback` (the torso's forward).
    static func front(bend raw: SIMD3<Float>, along axis: SIMD3<Float>, fallback: SIMD3<Float>) -> SIMD3<Float> {
        let a = simd_length(axis) > 1e-5 ? simd_normalize(axis) : SIMD3<Float>(0, -1, 0)
        let perp = raw - a * simd_dot(raw, a)
        let amount = simd_length(perp)
        let w = simd_smoothstep(0.08, 0.35, amount)
        let fb = fallback - a * simd_dot(fallback, a)
        let mixed = (amount > 1e-5 ? perp / amount : .zero) * w + fb * (1 - w)
        return simd_length(mixed) > 1e-4 ? simd_normalize(mixed) : fb
    }

    func lerp(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ f: Float) -> SIMD3<Float> { a + (b - a) * f }

    var shapes: [Shape] {
        var out: [Shape] = []

        // Base torso: a slim core whose back stays where poses expect it (benches, pads).
        var core = Shape.ovalCapsule(pose[.pelvis], pose[.chest] + y * Stickman.torsoAboveChest, side: x,
                                     width: 0.15, depth: 0.115, taper: 0.86, color: Self.skin)
        core.center -= z * (Stickman.backContact - 0.115)
        out.append(core)
        out.append(.ellipsoid(t(0, 0.30, -0.03), frame: torsoFrame, radii: [0.165, 0.15, 0.12], color: Self.skin))  // rib cage
        // Shorts: the pelvis, worn.
        out.append(.ellipsoid(t(0, -0.035, -0.02), frame: torsoFrame, radii: [0.15, 0.095, 0.118], color: Self.shortsLine))

        for s: Float in [1, -1] {
            out.append(torsoMuscle(0.074 * s, 0.335, 0.068, [0.09, 0.064, 0.036], .chest))        // pec: a flat plate
            out.append(torsoMuscle(0.12 * s, 0.25, -0.055, [0.058, 0.14, 0.072], .lats))         // lat
            out.append(torsoMuscle(0.072 * s, 0.36, -0.1, [0.06, 0.07, 0.03], .upperBack))       // rhomboid
            out.append(torsoMuscle(0.04 * s, 0.13, -0.112, [0.03, 0.1, 0.022], .lowerBack))      // spinal erector
            out.append(torsoMuscle(0.112 * s, 0.11, 0.0, [0.04, 0.075, 0.07], .obliques))        // oblique
            out.append(torsoMuscle(0.07 * s, -0.08, -0.06, [0.086, 0.092, 0.08], .glutes,
                                   color: Self.shortsLine))                                      // glute, under the shorts
            out.append(torsoMuscle(0.135 * s, -0.04, 0.0, [0.04, 0.07, 0.06], .abductors,
                                   color: Self.shortsLine))                                      // hip side
            for row in [Float(0.06), 0.12, 0.18] {                                              // abs: shallow pads
                out.append(torsoMuscle(0.037 * s, row, 0.06, [0.04, 0.031, 0.012], .abs))
            }
        }
        out.append(torsoMuscle(0, 0.455, -0.045, [0.125, 0.07, 0.07], .traps))  // traps

        // Neck and head.
        out.append(.taperedCapsule(pose[.neck] - y * 0.05, pose[.head] - y * 0.03, radiusA: 0.078, radiusB: 0.056, color: Self.skin))
        var headUp = pose[.head] - pose[.neck]
        headUp = simd_length(headUp) > 1e-5 ? simd_normalize(headUp) : y
        out.append(.ovalCapsule(pose[.head] - headUp * 0.03, pose[.head] - headUp * 0.002, side: x,
                                width: Stickman.headWidth * 0.95, depth: Stickman.headDepth * 0.97, color: Self.skin))

        for side in [(Joint.shoulderL, Joint.elbowL, Joint.wristL), (.shoulderR, .elbowR, .wristR)] {
            out += arm(side.0, side.1, side.2)
        }
        for side in [(Joint.hipL, Joint.kneeL, Joint.ankleL, Joint.toeL), (.hipR, .kneeR, .ankleR, .toeR)] {
            out += leg(side.0, side.1, side.2, side.3)
        }
        return out
    }

    func arm(_ sh: Joint, _ el: Joint, _ wr: Joint) -> [Shape] {
        let s = pose[sh], e = pose[el], w = pose[wr]
        let upper = e - s, fore = w - e
        let front = Self.front(bend: fore, along: upper, fallback: z)
        let fu = Self.frame(axis: upper, front: front, fallback: z)
        let ff = Self.frame(axis: fore, front: front, fallback: z)
        var outward = s - pose[.chest]
        outward -= fu.columns.1 * simd_dot(outward, fu.columns.1)
        outward = simd_length(outward) > 1e-5 ? simd_normalize(outward) : x

        var out: [Shape] = [
            .taperedCapsule(s, e, radiusA: 0.05, radiusB: 0.04, color: Self.skin),
            .taperedCapsule(e, w, radiusA: 0.04, radiusB: 0.031, color: Self.skin),
            muscle(s + fu.columns.1 * 0.032 + outward * 0.01, fu, [0.066, 0.082, 0.064], .shoulders),  // deltoid
            muscle(lerp(s, e, 0.56) + fu.columns.2 * 0.02, fu, [0.04, 0.085, 0.041], .biceps),         // biceps
            muscle(lerp(s, e, 0.42) - fu.columns.2 * 0.022, fu, [0.044, 0.10, 0.04], .triceps),        // triceps
            muscle(lerp(e, w, 0.27) + ff.columns.2 * 0.006, ff, [0.045, 0.085, 0.04], .forearms),      // forearm
        ]
        // Hand: a flat mitten continuing the forearm, palm facing the arm's front.
        var along = fore
        along = simd_length(along) > 1e-5 ? simd_normalize(along) : [0, -1, 0]
        out.append(.ovalCapsule(w, w + along * Stickman.handLength, side: ff.columns.0, width: 0.041, depth: 0.026,
                                taper: 0.85, color: Self.skin))
        return out
    }

    func leg(_ hp: Joint, _ kn: Joint, _ an: Joint, _ to: Joint) -> [Shape] {
        let h = pose[hp], k = pose[kn], a = pose[an], toe = pose[to]
        let thighAxis = k - h, shinAxis = a - k
        // Quads face away from the way the shin folds; the shin's front follows the foot.
        let thighFront = Self.front(bend: -shinAxis, along: thighAxis, fallback: z)
        let shinFront = Self.front(bend: toe - a, along: shinAxis, fallback: z)
        let ft = Self.frame(axis: thighAxis, front: thighFront, fallback: z)
        let fs = Self.frame(axis: shinAxis, front: shinFront, fallback: z)
        var inward = pose[.pelvis] - h
        inward -= ft.columns.1 * simd_dot(inward, ft.columns.1)
        inward = simd_length(inward) > 1e-5 ? simd_normalize(inward) : -x

        return [
            .taperedCapsule(h, k, radiusA: 0.084, radiusB: 0.054, color: Self.skin),
            .taperedCapsule(k, a, radiusA: 0.05, radiusB: 0.032, color: Self.skin),
            .ovalCapsule(a, toe, side: x, width: 0.042, depth: 0.03, taper: 1.08, color: Self.skin),        // foot
            // Shorts leg: covers the top of the thigh.
            .taperedCapsule(h - ft.columns.1 * 0.02 + inward * 0.004, lerp(h, k, 0.26) + inward * 0.004,
                            radiusA: 0.094, radiusB: 0.088, color: Self.shortsLine),
            muscle(lerp(h, k, 0.52) + ft.columns.2 * 0.028, ft, [0.072, 0.155, 0.06], .quads),               // quads
            muscle(lerp(h, k, 0.58) + ft.columns.2 * 0.012 - inward * 0.034, ft, [0.046, 0.125, 0.048], .quads), // outer quad
            muscle(lerp(h, k, 0.78) + ft.columns.2 * 0.02 + inward * 0.032, ft, [0.05, 0.07, 0.048], .quads),// inner quad
            muscle(lerp(h, k, 0.55) - ft.columns.2 * 0.03, ft, [0.064, 0.15, 0.054], .hamstrings),           // hamstrings
            muscle(lerp(h, k, 0.42) + inward * 0.035, ft, [0.048, 0.09, 0.052], .adductors),                 // adductors
            muscle(lerp(k, a, 0.27) - fs.columns.2 * 0.028, fs, [0.056, 0.115, 0.048], .calves),             // calf
            muscle(lerp(k, a, 0.36) + fs.columns.2 * 0.012, fs, [0.027, 0.12, 0.027], .none),                // shin front
        ]
    }
}
