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

/// A capsule drawn between two joints.
public struct Bone: Sendable {
    public var from: Joint
    public var to: Joint
    public var radius: Float
    public var color: SIMD4<Float>
}

/// Turns a pose into shapes. Proportions here are what make every exercise look consistent.
public enum Stickman {
    public static let headRadius: Float = 0.128
    public static let handRadius: Float = 0.052

    public static let bones: [Bone] = {
        let body = Palette.body
        var bones: [Bone] = [
            Bone(from: .pelvis, to: .chest, radius: 0.15, color: body),
            Bone(from: .shoulderL, to: .shoulderR, radius: 0.072, color: body),
            Bone(from: .hipL, to: .hipR, radius: 0.092, color: body),
            Bone(from: .neck, to: .head, radius: 0.05, color: body),
        ]
        for side in [(Joint.shoulderL, Joint.elbowL, Joint.wristL), (.shoulderR, .elbowR, .wristR)] {
            bones.append(Bone(from: side.0, to: side.1, radius: 0.06, color: body))
            bones.append(Bone(from: side.1, to: side.2, radius: 0.052, color: body))
        }
        for side in [(Joint.hipL, Joint.kneeL, Joint.ankleL, Joint.toeL), (.hipR, .kneeR, .ankleR, .toeR)] {
            bones.append(Bone(from: side.0, to: side.1, radius: 0.086, color: body))
            bones.append(Bone(from: side.1, to: side.2, radius: 0.068, color: body))
            bones.append(Bone(from: side.2, to: side.3, radius: 0.052, color: body))
        }
        return bones
    }()

    public static func shapes(for pose: Pose) -> [Shape] {
        var shapes = bones.map { Shape.capsule(pose[$0.from], pose[$0.to], radius: $0.radius, color: $0.color) }
        shapes.append(.sphere(pose[.wristL], radius: handRadius, color: Palette.body))
        shapes.append(.sphere(pose[.wristR], radius: handRadius, color: Palette.body))
        shapes.append(.sphere(pose[.head], radius: headRadius, color: Palette.head))
        return shapes
    }
}
