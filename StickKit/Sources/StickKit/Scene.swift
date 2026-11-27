import simd

/// The primitive meshes everything is built from.
/// Capsule doubles as a sphere when both ends are the same point.
public enum ShapeKind: Int, Sendable, CaseIterable {
    case capsule
    case cylinder
    case box
    /// Ellipsoid with independent radii on each local axis (`half`). Muscles.
    case ellipsoid
}

/// One primitive instance in world space (metres, Y up, the figure faces +Z).
///
/// The local meshes are unit-sized and centred on the origin with their long axis on Y,
/// so every shape is just a centre, a rotation and half-extents:
/// - capsule:  half = (radius across X, half length of the straight part, radius across Z);
///             `taper` scales the end at `a` (the local -Y end), so limbs can narrow
/// - cylinder: half = (radius, half length, radius)
/// - box:      half = half size on each local axis
public struct Shape: Sendable {
    public var kind: ShapeKind
    public var center: SIMD3<Float>
    public var rotation: simd_float3x3
    public var half: SIMD3<Float>
    /// Capsules only: radius at the `a` end relative to the `b` end.
    public var taper: Float
    public var color: SIMD4<Float>
    /// Which muscle this shape is, so an exercise can highlight the ones it works. Not sent to the GPU.
    public var tag: MuscleTag = .none
    /// Part of the shape-built figure; skipped when the skinned athlete is drawn instead.
    public var isFigure = false

    public init(kind: ShapeKind, center: SIMD3<Float>, rotation: simd_float3x3, half: SIMD3<Float>, taper: Float = 1, color: SIMD4<Float>) {
        self.kind = kind
        self.center = center
        self.rotation = rotation
        self.half = half
        self.taper = taper
        self.color = color
    }

    /// Rounded limb between two points. Pass the same point twice for a sphere.
    public static func capsule(_ a: SIMD3<Float>, _ b: SIMD3<Float>, radius: Float, color: SIMD4<Float>) -> Shape {
        let (center, rotation, halfLength) = segment(a, b)
        return Shape(kind: .capsule, center: center, rotation: rotation, half: [radius, halfLength, radius], color: color)
    }

    /// Rounded limb that narrows from `radiusA` at `a` to `radiusB` at `b`.
    /// Give neighbouring limbs the same radius where they meet and the joint blends smoothly.
    public static func taperedCapsule(_ a: SIMD3<Float>, _ b: SIMD3<Float>, radiusA: Float, radiusB: Float, color: SIMD4<Float>) -> Shape {
        let (center, rotation, halfLength) = segment(a, b)
        return Shape(kind: .capsule, center: center, rotation: rotation, half: [radiusB, halfLength, radiusB],
                     taper: radiusA / max(radiusB, 1e-4), color: color)
    }

    /// Oval rounded body from `a` (bottom) to `b` (top). `width` runs along `side`, `depth` across it;
    /// both are top-end sizes, and the bottom is scaled by `taper`.
    public static func ovalCapsule(_ a: SIMD3<Float>, _ b: SIMD3<Float>, side: SIMD3<Float>, width: Float, depth: Float,
                                   taper: Float = 1, color: SIMD4<Float>) -> Shape {
        let d = b - a
        let length = simd_length(d)
        let y = length > 1e-5 ? d / length : SIMD3<Float>(0, 1, 0)
        var x = side - y * simd_dot(side, y)
        if simd_length(x) < 1e-4 { x = simd_cross(y, [0, 0, 1]) }
        x = simd_normalize(x)
        let z = simd_cross(x, y)
        return Shape(kind: .capsule, center: (a + b) * 0.5, rotation: simd_float3x3(columns: (x, y, z)),
                     half: [width, length * 0.5, depth], taper: taper, color: color)
    }

    /// Ellipsoid centred at `center`, with `radii` along the columns of `frame` (x, y, z).
    /// `color.w` scales its outline: muscles use thin lines so they read as definition, not cartoon.
    public static func ellipsoid(_ center: SIMD3<Float>, frame: simd_float3x3, radii: SIMD3<Float>, color: SIMD4<Float>) -> Shape {
        Shape(kind: .ellipsoid, center: center, rotation: frame, half: radii, color: color)
    }

    public static func sphere(_ p: SIMD3<Float>, radius: Float, color: SIMD4<Float>) -> Shape {
        capsule(p, p, radius: radius, color: color)
    }

    /// Flat-capped cylinder between two points: bars, plates, handles, cable pulleys.
    public static func cylinder(_ a: SIMD3<Float>, _ b: SIMD3<Float>, radius: Float, color: SIMD4<Float>) -> Shape {
        let (center, rotation, halfLength) = segment(a, b)
        return Shape(kind: .cylinder, center: center, rotation: rotation, half: [radius, halfLength, radius], color: color)
    }

    /// Box with a turn around the vertical axis: benches, pads, machine frames.
    public static func box(center: SIMD3<Float>, size: SIMD3<Float>, yaw: Float = 0, color: SIMD4<Float>) -> Shape {
        let rotation = simd_float3x3(simd_quatf(angle: yaw, axis: [0, 1, 0]))
        return Shape(kind: .box, center: center, rotation: rotation, half: size * 0.5, color: color)
    }

    /// Box whose long (Y) axis runs from `a` to `b`: tubes and struts at any angle.
    public static func strut(_ a: SIMD3<Float>, _ b: SIMD3<Float>, thickness: Float, color: SIMD4<Float>) -> Shape {
        let (center, rotation, halfLength) = segment(a, b)
        return Shape(kind: .box, center: center, rotation: rotation, half: [thickness * 0.5, halfLength, thickness * 0.5], color: color)
    }

    /// Flat board from `a` to `b`: `width` runs side to side (world X), `thickness` across the remaining axis.
    public static func slab(_ a: SIMD3<Float>, _ b: SIMD3<Float>, width: Float, thickness: Float, color: SIMD4<Float>) -> Shape {
        let d = b - a
        let length = simd_length(d)
        let center = (a + b) * 0.5
        guard length > 1e-5 else {
            return Shape(kind: .box, center: center, rotation: matrix_identity_float3x3, half: [width / 2, 0, thickness / 2], color: color)
        }
        let y = d / length
        var x = SIMD3<Float>(1, 0, 0) - y * y.x
        if simd_length(x) < 1e-3 { x = SIMD3<Float>(0, 0, 1) - y * y.z }
        x = simd_normalize(x)
        let z = simd_cross(x, y)
        return Shape(kind: .box, center: center, rotation: simd_float3x3(columns: (x, y, z)),
                     half: [width / 2, length / 2, thickness / 2], color: color)
    }

    private static func segment(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> (SIMD3<Float>, simd_float3x3, Float) {
        let d = b - a
        let length = simd_length(d)
        let center = (a + b) * 0.5
        guard length > 1e-5 else { return (center, matrix_identity_float3x3, 0) }
        let y = d / length
        let reference: SIMD3<Float> = abs(y.y) < 0.95 ? [0, 1, 0] : [0, 0, 1]
        let x = simd_normalize(simd_cross(y, reference))
        let z = simd_cross(x, y)
        return (center, simd_float3x3(columns: (x, y, z)), length * 0.5)
    }
}

/// Everything drawn for one exercise frame.
public struct StickScene: Sendable {
    public var name: String
    public var shapes: [Shape]
    /// Point the orbit camera circles around.
    public var focus: SIMD3<Float>
    /// The figure's joints, when it has one; the renderer poses the skinned athlete from them.
    public var pose: Pose?
    /// Where each fist (left, right) closes around a handle this frame.
    public var grips: [HandGrip?]
    /// Hands (left, right) open and flat this frame, turned so the palm and fingers face the given ways.
    public var flatHands: [FlatHand?]
    /// Open both hands where they are, relaxed, instead of making fists (an anatomy chart).
    public var relaxedHands: Bool

    public init(name: String, shapes: [Shape], focus: SIMD3<Float> = [0, 0.85, 0], pose: Pose? = nil, grips: [HandGrip?] = [nil, nil],
                flatHands: [FlatHand?] = [nil, nil], relaxedHands: Bool = false) {
        self.name = name
        self.shapes = shapes
        self.focus = focus
        self.pose = pose
        self.grips = grips
        self.flatHands = flatHands
        self.relaxedHands = relaxedHands
    }
}

/// Flat colour set, in display (sRGB) values.
/// The figure's muscle groups.
public enum MuscleTag: UInt8, Sendable, CaseIterable {
    case none, chest, abs, obliques, lats, upperBack, lowerBack, traps, shoulders, biceps, triceps, forearms
    case glutes, quads, hamstrings, adductors, abductors, calves

    /// Maps a catalog muscle name ("quadriceps", "upper_back", …) to the figure's groups.
    public static func from(_ name: String) -> [MuscleTag] {
        switch name {
        case "chest": [.chest]
        case "abdominals": [.abs, .obliques]
        case "lats": [.lats]
        case "upper_back": [.upperBack, .traps]
        case "lower_back": [.lowerBack]
        case "traps": [.traps]
        case "shoulders": [.shoulders]
        case "biceps": [.biceps]
        case "triceps": [.triceps]
        case "forearms": [.forearms]
        case "glutes": [.glutes]
        case "quadriceps": [.quads]
        case "hamstrings": [.hamstrings]
        case "adductors": [.adductors]
        case "abductors": [.abductors, .glutes]
        case "calves": [.calves]
        default: []
        }
    }
}

/// Which muscles to colour: the main ones fully, the helpers in a lighter tint.
public struct MuscleHighlight: Sendable, Equatable {
    public var primary: Set<MuscleTag>
    public var secondary: Set<MuscleTag>
    public var color: SIMD3<Float>

    public init(primary: Set<MuscleTag>, secondary: Set<MuscleTag> = [], color: SIMD3<Float> = [0.96, 0.38, 0.16]) {
        self.primary = primary
        self.secondary = secondary.subtracting(primary)
        self.color = color
    }

    public static let none = MuscleHighlight(primary: [])
    public var isEmpty: Bool { primary.isEmpty && secondary.isEmpty }

    /// The colour a muscle with this tag should be drawn, or nil to keep its own.
    func color(for tag: MuscleTag, base: SIMD4<Float>) -> SIMD4<Float>? {
        guard tag != .none else { return nil }
        if primary.contains(tag) { return SIMD4(color, base.w) }
        if secondary.contains(tag) { return SIMD4(simd_mix(SIMD3(base.x, base.y, base.z), color, SIMD3<Float>(repeating: 0.5)), base.w) }
        return nil
    }
}

/// What the figure stands in front of: a vertical gradient with a soft spotlight, and the floor grid.
public struct Backdrop: Sendable, Equatable {
    public var top: SIMD3<Float>
    public var bottom: SIMD3<Float>
    /// Strength of the spotlight behind the figure.
    public var glow: Float
    /// Floor grid colour (drawn faintly).
    public var line: SIMD3<Float>
    /// Replaces `Palette.accent` (plates, weight stacks) when set.
    public var accent: SIMD3<Float>?

    public init(top: SIMD3<Float>, bottom: SIMD3<Float>, glow: Float, line: SIMD3<Float>, accent: SIMD3<Float>? = nil) {
        self.top = top
        self.bottom = bottom
        self.glow = glow
        self.line = line
        self.accent = accent
    }

    /// A dark stage under a spotlight.
    public static let stage = Backdrop(top: [0.105, 0.110, 0.122], bottom: [0.050, 0.053, 0.060], glow: 0.085, line: [1, 1, 1])
    /// A light photo studio: pale grey sweep, darker floor lines.
    public static let studio = Backdrop(top: [0.900, 0.902, 0.910], bottom: [0.800, 0.804, 0.815], glow: 0.07, line: [0, 0, 0],
                                         accent: [0.17, 0.17, 0.19])
}

public enum Palette {
    public static let body: SIMD4<Float> = [0.94, 0.945, 0.955, 1]
    public static let head: SIMD4<Float> = [0.66, 0.68, 0.72, 1]
    /// Plate yellow, matching the app's Theme.signal.
    public static let accent: SIMD4<Float> = [1.0, 0.78, 0.17, 1]
    public static let steel: SIMD4<Float> = [0.64, 0.67, 0.72, 1]
    public static let frame: SIMD4<Float> = [0.36, 0.38, 0.42, 1]
    public static let pad: SIMD4<Float> = [0.25, 0.265, 0.29, 1]
    public static let outline: SIMD4<Float> = [0.075, 0.08, 0.095, 1]
    /// The athlete's skin: a cool mid-light grey, like an anatomy illustration.
    public static let skin: SIMD4<Float> = [0.80, 0.81, 0.83, 1]
    /// Eyes and hair.
    public static let hair: SIMD4<Float> = [0.22, 0.22, 0.24, 1]
    /// Training shorts.
    public static let shorts: SIMD4<Float> = [0.22, 0.225, 0.24, 1]
}
