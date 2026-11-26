import simd

/// The three primitive meshes everything is built from.
/// Capsule doubles as a sphere when both ends are the same point.
public enum ShapeKind: Int, Sendable, CaseIterable {
    case capsule
    case cylinder
    case box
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

    public init(name: String, shapes: [Shape], focus: SIMD3<Float> = [0, 0.85, 0]) {
        self.name = name
        self.shapes = shapes
        self.focus = focus
    }
}

/// Flat colour set, in display (sRGB) values.
public enum Palette {
    public static let body: SIMD4<Float> = [0.94, 0.945, 0.955, 1]
    public static let head: SIMD4<Float> = [0.66, 0.68, 0.72, 1]
    public static let accent: SIMD4<Float> = [0.16, 0.47, 0.98, 1]
    public static let steel: SIMD4<Float> = [0.64, 0.67, 0.72, 1]
    public static let frame: SIMD4<Float> = [0.36, 0.38, 0.42, 1]
    public static let pad: SIMD4<Float> = [0.25, 0.265, 0.29, 1]
    public static let outline: SIMD4<Float> = [0.075, 0.08, 0.095, 1]
}
