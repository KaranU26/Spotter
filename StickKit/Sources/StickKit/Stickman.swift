import simd

/// The 18 points a figure is made of. "L" is the figure's own left, which is +X
/// because the figure faces +Z.
public enum Joint: Int, CaseIterable, Sendable {
    case head, neck, chest, pelvis
    case shoulderL, elbowL, wristL
    case shoulderR, elbowR, wristR
    case hipL, kneeL, ankleL, toeL
    case hipR, kneeR, ankleR, toeR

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

    public static func shapes(for pose: Pose) -> [Shape] {
        var shapes = bones.map {
            Shape.taperedCapsule(pose[$0.from], pose[$0.to], radiusA: $0.radius, radiusB: $0.radiusTo, color: $0.color)
        }

        // Torso, from pelvis to just above the chest, shifted back so its back stays where poses expect it.
        let side = pose[.hipL] - pose[.hipR]
        var up = pose[.chest] - pose[.pelvis]
        up = simd_length(up) > 1e-5 ? simd_normalize(up) : [0, 1, 0]
        var torso = Shape.ovalCapsule(pose[.pelvis], pose[.chest] + up * torsoAboveChest, side: side,
                                      width: torsoWidth, depth: torsoDepth, taper: torsoTaper, color: Palette.body)
        torso.center -= torso.rotation.columns.2 * (backContact - torsoDepth)
        shapes.append(torso)

        // Hands: short mittens continuing the forearm.
        for (elbow, wrist) in [(Joint.elbowL, Joint.wristL), (.elbowR, .wristR)] {
            var along = pose[wrist] - pose[elbow]
            along = simd_length(along) > 1e-5 ? simd_normalize(along) : [0, -1, 0]
            shapes.append(.taperedCapsule(pose[wrist], pose[wrist] + along * handLength,
                                          radiusA: Self.wrist, radiusB: fingertips, color: Palette.body))
        }

        // Head: slightly egg-shaped, tilted with the neck.
        var headUp = pose[.head] - pose[.neck]
        headUp = simd_length(headUp) > 1e-5 ? simd_normalize(headUp) : [0, 1, 0]
        shapes.append(.ovalCapsule(pose[.head] - headUp * 0.012, pose[.head] + headUp * 0.012, side: side,
                                   width: headWidth, depth: headDepth, color: Palette.head))
        return shapes
    }
}
