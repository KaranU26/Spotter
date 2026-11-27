import simd

/// Named colours that props can refer to by index in a file.
public enum PaletteColor: UInt8, Sendable, CaseIterable {
    case body, head, accent, steel, frame, pad

    public var rgba: SIMD4<Float> {
        switch self {
        case .body: Palette.body
        case .head: Palette.head
        case .accent: Palette.accent
        case .steel: Palette.steel
        case .frame: Palette.frame
        case .pad: Palette.pad
        }
    }
}

/// A place a prop is pinned to: a fixed spot, or an animated point plus a world-space offset.
public enum Anchor: Sendable, Equatable {
    case fixed(SIMD3<Float>)
    case point(Int, offset: SIMD3<Float>)

    public func resolve(_ p: [SIMD3<Float>]) -> SIMD3<Float> {
        switch self {
        case let .fixed(v): v
        case let .point(i, offset): p[i] + offset
        }
    }
}

/// Cross-section of a `link` prop.
public enum LinkShape: UInt8, Sendable, CaseIterable {
    /// Round, flat ends. `width` is the diameter. Cables, bars, poles, pulleys.
    case cylinder
    /// Round, rounded ends. `width` is the diameter. Rollers, handles.
    case capsule
    /// Flat board: `width` side to side (world X), `thickness` the other way. Pads, levers, seat backs.
    case slab
}

/// Equipment in an animation. Moving props hang off animated points;
/// static ones (benches, machine frames) are stored once.
public enum Prop: Sendable, Equatable {
    /// Bar through two points (normally the wrists), centred between them.
    case barbell(a: Int, b: Int, plateRadius: Float)
    /// Dumbbell held at a point, handle along a fixed direction.
    case dumbbell(point: Int, axis: SIMD3<Float>)
    case box(center: SIMD3<Float>, size: SIMD3<Float>, yaw: Float, color: PaletteColor)
    case cylinder(a: SIMD3<Float>, b: SIMD3<Float>, radius: Float, color: PaletteColor)
    /// Anything stretched between two anchors: a cable from a pulley to a hand, a machine lever
    /// from its pivot to a pad, an inclined bench back.
    case link(from: Anchor, to: Anchor, shape: LinkShape, width: Float, thickness: Float, color: PaletteColor)
    /// Box that moves with an animated point: a leg-press sled, a leg-extension pad.
    case attachedBox(at: Anchor, size: SIMD3<Float>, yaw: Float, color: PaletteColor)
    /// Kettlebell held at `handle`, hanging away from `along` (normally the elbow).
    case kettlebell(handle: Int, along: Int)
    /// An open, flat hand at a wrist instead of a fist: the palm faces `palm` (down on the floor in a
    /// push-up, up under the bar in a front rack) and the fingers point along `fingers`. World directions.
    case flatHand(wrist: Int, palm: SIMD3<Float>, fingers: SIMD3<Float>)

    /// A dumbbell's handle as held this frame. A handle in the plane the arm bends in (hammer curls,
    /// kickbacks) stays at right angles to the forearm as the elbow bends, like a real neutral grip;
    /// any other handle just stays across the forearm.
    static func handleAxis(point: Int, axis: SIMD3<Float>, points p: [SIMD3<Float>]) -> SIMD3<Float> {
        let a = simd_normalize(axis)
        let arm: (Int, Int)? = point == Joint.wristL.rawValue ? (Joint.shoulderL.rawValue, Joint.elbowL.rawValue)
            : point == Joint.wristR.rawValue ? (Joint.shoulderR.rawValue, Joint.elbowR.rawValue) : nil
        guard let (s, e) = arm else { return a }
        let fore = p[point] - p[e], upper = p[e] - p[s]
        guard simd_length(fore) > 1e-4, simd_length(upper) > 1e-4 else { return a }
        let f = simd_normalize(fore)
        let hinge = simd_cross(simd_normalize(upper), f)
        if simd_length(hinge) > 0.15, abs(simd_dot(a, simd_normalize(hinge))) < 0.5 {
            return simd_normalize(simd_cross(simd_normalize(hinge), f))
        }
        let across = a - f * simd_dot(a, f)
        return simd_length(across) > 0.2 ? simd_normalize(across) : a
    }

    /// Animated points this prop reads, for validating files.
    var pointIndices: [Int] {
        func anchor(_ a: Anchor) -> [Int] {
            if case let .point(i, _) = a { [i] } else { [] }
        }
        switch self {
        case let .barbell(a, b, _): return [a, b]
        case let .dumbbell(point, _): return [point]
        case .box, .cylinder: return []
        case let .link(from, to, _, _, _, _): return anchor(from) + anchor(to)
        case let .attachedBox(at, _, _, _): return anchor(at)
        case let .kettlebell(handle, along): return [handle, along]
        case let .flatHand(wrist, _, _): return [wrist]
        }
    }

    func shapes(points p: [SIMD3<Float>]) -> [Shape] {
        switch self {
        case let .barbell(a, b, plateRadius):
            let axis = p[a] - p[b]
            return Equipment.barbell(center: (p[a] + p[b]) * 0.5,
                                     axis: simd_length(axis) > 1e-4 ? axis : [1, 0, 0],
                                     plateRadius: plateRadius)
        case let .dumbbell(point, axis):
            return Equipment.dumbbell(center: p[point], axis: Self.handleAxis(point: point, axis: axis, points: p))
        case let .box(center, size, yaw, color):
            return [.box(center: center, size: size, yaw: yaw, color: color.rgba)]
        case let .cylinder(a, b, radius, color):
            return [.cylinder(a, b, radius: radius, color: color.rgba)]
        case let .link(from, to, shape, width, thickness, color):
            let a = from.resolve(p), b = to.resolve(p)
            switch shape {
            case .cylinder: return [.cylinder(a, b, radius: width / 2, color: color.rgba)]
            case .capsule: return [.capsule(a, b, radius: width / 2, color: color.rgba)]
            case .slab: return [.slab(a, b, width: width, thickness: thickness, color: color.rgba)]
            }
        case let .attachedBox(at, size, yaw, color):
            return [.box(center: at.resolve(p), size: size, yaw: yaw, color: color.rgba)]
        case let .kettlebell(handle, along):
            return Equipment.kettlebell(handle: p[handle], hangingAwayFrom: p[along])
        case .flatHand:
            return []
        }
    }
}

/// One looping rep: point positions sampled at even times over `duration`, plus props.
///
/// The first 19 points are the skeleton in `Joint` order; any after that are extra
/// animated points for props (a sled, a cable handle). The last frame flows back into the first.
public struct StickAnimation: Sendable {
    public var duration: Float
    public var pointCount: Int
    public var frames: [[SIMD3<Float>]]
    public var props: [Prop]

    public init(duration: Float, frames: [[SIMD3<Float>]], props: [Prop] = []) {
        precondition(!frames.isEmpty, "an animation needs at least one frame")
        precondition(duration > 0)
        let count = frames[0].count
        precondition(count >= Joint.allCases.count, "the first points must be the skeleton")
        precondition(frames.allSatisfy { $0.count == count }, "every frame needs the same number of points")
        precondition(props.allSatisfy { $0.pointIndices.allSatisfy { $0 < count } }, "a prop refers to a point that doesn't exist")
        self.duration = duration
        self.pointCount = count
        self.frames = frames
        self.props = props
    }

    /// Points at a time in seconds; wraps around so playback loops seamlessly.
    ///
    /// Uses a closed cubic Hermite spline with monotone (Fritsch–Carlson style) tangents:
    /// smooth through every sample, but it never overshoots, so a bar that stops on the floor
    /// doesn't dip into it and a pause stays perfectly still.
    public func points(at time: Double) -> [SIMD3<Float>] {
        let n = frames.count
        guard n > 1 else { return frames[0] }
        var phase = time.truncatingRemainder(dividingBy: Double(duration)) / Double(duration)
        if phase < 0 { phase += 1 }
        let position = phase * Double(n)
        let i = Int(position) % n
        let t = Float(position - position.rounded(.down))

        let p0 = frames[(i - 1 + n) % n], p1 = frames[i], p2 = frames[(i + 1) % n], p3 = frames[(i + 2) % n]
        let t2 = t * t, t3 = t2 * t
        let h00 = 2 * t3 - 3 * t2 + 1
        let h10 = t3 - 2 * t2 + t
        let h01 = -2 * t3 + 3 * t2
        let h11 = t3 - t2
        var points = (0..<pointCount).map { k in
            let m1 = Self.tangent(p0[k], p1[k], p2[k])
            let m2 = Self.tangent(p1[k], p2[k], p3[k])
            return p1[k] * h00 + m1 * h10 + p2[k] * h01 + m2 * h11
        }
        keepLimbLengths(&points)
        return points
    }

    /// Arms and legs as (root, middle, end) joint indices.
    private static let limbs: [(Int, Int, Int)] = [
        (Joint.hipL.rawValue, Joint.kneeL.rawValue, Joint.ankleL.rawValue),
        (Joint.hipR.rawValue, Joint.kneeR.rawValue, Joint.ankleR.rawValue),
        (Joint.shoulderL.rawValue, Joint.elbowL.rawValue, Joint.wristL.rawValue),
        (Joint.shoulderR.rawValue, Joint.elbowR.rawValue, Joint.wristR.rawValue),
    ]

    /// Interpolating joints one by one can shorten a fast-swinging limb between samples.
    /// Re-solve each knee and elbow with two-bone IK so limb lengths match the file exactly,
    /// keeping hands and feet where the spline put them (on the bar, on the floor).
    private func keepLimbLengths(_ p: inout [SIMD3<Float>]) {
        let reference = frames[0]
        for (root, middle, end) in Self.limbs {
            let upper = simd_distance(reference[root], reference[middle])
            let lower = simd_distance(reference[middle], reference[end])
            // Leave limbs that are already right alone, so stored frames play back exactly.
            if abs(simd_distance(p[root], p[middle]) - upper) < 0.002, abs(simd_distance(p[middle], p[end]) - lower) < 0.002 { continue }
            let bend = p[middle] - (p[root] + p[end]) * 0.5
            guard simd_length(bend) > 1e-5 else { continue }
            p[middle] = IK.twoBone(root: p[root], target: p[end], upper: upper, lower: lower, pole: bend)
        }
    }

    /// Slope at `b` that keeps each coordinate monotone between samples:
    /// zero at a turning point or pause, otherwise the average slope capped at 3× the smaller side.
    private static func tangent(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> SIMD3<Float> {
        let before = b - a, after = c - b
        var m = SIMD3<Float>.zero
        for axis in 0..<3 where before[axis] * after[axis] > 0 {
            let average = (before[axis] + after[axis]) / 2
            let limit = 3 * min(abs(before[axis]), abs(after[axis]))
            m[axis] = average > 0 ? min(average, limit) : max(average, -limit)
        }
        return m
    }

    public func pose(at time: Double) -> Pose {
        Pose(points: Array(points(at: time).prefix(Joint.allCases.count)))
    }

    public func shapes(at time: Double) -> [Shape] {
        let p = points(at: time)
        let pose = Pose(points: Array(p.prefix(Joint.allCases.count)))
        return Stickman.shapes(for: pose) + props.flatMap { $0.shapes(points: p) }
    }

    /// Middle of everything the skeleton covers during the rep, for aiming the camera.
    public var focus: SIMD3<Float> {
        var lo = SIMD3<Float>(repeating: .infinity), hi = SIMD3<Float>(repeating: -.infinity)
        for frame in frames {
            for p in frame.prefix(Joint.allCases.count) {
                lo = simd_min(lo, p)
                hi = simd_max(hi, p)
            }
        }
        return [0, (lo.y + hi.y) * 0.5, (lo.z + hi.z) * 0.5]
    }

    /// Camera that fits the figure and all its equipment over the whole rep, so every exercise is framed alike.
    public func camera(yaw: Float = 0.7, pitch: Float = 0.2, margin: Float = 1.25) -> OrbitCamera {
        var lo = SIMD3<Float>(repeating: .infinity), hi = SIMD3<Float>(repeating: -.infinity)
        let times = frames.count == 1 ? [0.0] : (0..<frames.count).map { Double($0) / Double(frames.count) * Double(duration) }
        for time in times {
            for s in shapes(at: time) {
                // Loose bound: the shape's rotated half-extents, plus the end caps for capsules.
                let grow = s.kind == .capsule ? max(1, s.taper) : 1
                let r = abs(s.rotation.columns.0) * s.half.x * grow
                    + abs(s.rotation.columns.1) * (s.half.y + (s.kind == .capsule ? s.half.x * grow : 0))
                    + abs(s.rotation.columns.2) * s.half.z * grow
                lo = simd_min(lo, s.center - r)
                hi = simd_max(hi, s.center + r)
            }
        }
        lo.y = max(lo.y, 0)
        let size = hi - lo
        let radius = 0.5 * max(size.y, 0.8 * simd_length(SIMD2(size.x, size.z)))
        var camera = OrbitCamera(target: (lo + hi) / 2, yaw: yaw, pitch: pitch)
        camera.distance = (radius / tan(camera.fovY / 2) * margin).clamped(to: 2.5...8)
        return camera
    }

    public func scene(named name: String, at time: Double) -> StickScene {
        let p = points(at: time)
        let pose = Pose(points: Array(p.prefix(Joint.allCases.count)))
        guard let model = BodyModel.athlete else {
            return StickScene(name: name, shapes: shapes(at: time), focus: focus, pose: pose)
        }
        // The athlete's fists close around the equipment; movable props shift to meet them.
        let (grips, flat, propPoints) = Grip.solve(points: p, props: props, fistReach: model.fistReach)
        let shapes = Stickman.shapes(for: pose) + props.flatMap { $0.shapes(points: propPoints) }
        return StickScene(name: name, shapes: shapes, focus: focus, pose: pose, grips: grips, flatHands: flat)
    }
}
