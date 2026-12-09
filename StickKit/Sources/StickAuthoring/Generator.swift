import Foundation
import simd
import StickKit

public enum GeneratorError: Error, CustomStringConvertible {
    case invalid(String)

    public var description: String {
        switch self {
        case let .invalid(message): message
        }
    }
}

/// The result of turning one definition into an animation.
public struct GeneratedExercise: Sendable {
    /// File name without extension, e.g. "back-squat".
    public var id: String
    public var definition: ExerciseDefinition
    public var animation: StickAnimation
    /// Things that look wrong but don't stop baking: limbs that can't reach, parts through the floor.
    public var warnings: [String]
    /// Set for variants (`reuses`): the exercise whose animation file this one shares.
    public var reusedFrom: String?
}

public enum Generator {
    public static let definitionExtension = "json5"

    public static func generate(contentsOf url: URL) throws -> GeneratedExercise {
        try generate(ExerciseDefinition.load(url), id: url.deletingPathExtension().lastPathComponent)
    }

    public static func generate(_ definition: ExerciseDefinition, id: String) throws -> GeneratedExercise {
        if let base = definition.reuses {
            throw GeneratorError.invalid("reuses \"\(base)\"; variants are generated together with their folder")
        }
        let poses = try resolvePoses(definition)
        let keys = definition.timeline ?? []
        guard let duration = definition.duration, duration > 0 else { throw GeneratorError.invalid("duration must be set and above 0") }
        // The file stores the duration in whole milliseconds and the frame count, both as u16.
        let milliseconds = (duration * 1000).rounded()
        guard milliseconds >= 1, milliseconds <= Float(UInt16.max) else {
            throw GeneratorError.invalid("duration must be between 0.001 and 65.535 seconds")
        }
        if let samples = definition.samples, !(1...Int(UInt16.max)).contains(samples) {
            throw GeneratorError.invalid("samples must be between 1 and \(UInt16.max)")
        }
        guard !keys.isEmpty else { throw GeneratorError.invalid("timeline is empty") }
        // JSON5 allows NaN and Infinity, which would slip past every comparison below.
        guard keys.allSatisfy({ $0.at.isFinite }) else { throw GeneratorError.invalid("timeline times must be finite numbers") }
        for (a, b) in zip(keys, keys.dropFirst()) where b.at <= a.at {
            throw GeneratorError.invalid("timeline times must increase (\(a.at) then \(b.at))")
        }
        guard keys[0].at >= 0, keys[keys.count - 1].at < duration else {
            throw GeneratorError.invalid("timeline keys must be within 0 ..< duration (\(duration))")
        }
        // Keys closer than a millisecond are a typo, and would make the head spring take absurdly small steps. The
        // bound only needs to be roughly right, so Float rounding at its edge doesn't matter.
        let gaps = zip(keys, keys.dropFirst()).map { $1.at - $0.at } + [duration - keys[keys.count - 1].at + keys[0].at]
        if keys.count > 1, gaps.min()! < 0.000_999 {
            throw GeneratorError.invalid("timeline keys must be at least 0.001 s apart, counting the wrap from the last key to the first")
        }
        for key in keys where poses[key.pose] == nil {
            throw GeneratorError.invalid("timeline uses unknown pose \"\(key.pose)\"")
        }
        let props = try buildProps(definition.props ?? [])
        try validateCatalogFields(definition)

        let sampleCount = definition.samples ?? SecondaryMotion.sampleCount(duration: duration)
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
            for (what, amount) in solved.shortfalls {
                problems.note("\(what) can't reach its target", amount, at: time)
            }
            checkFloor(solved.pose, props: props, time: time, into: &problems)
            frames.append(solved.pose.points)
        }

        // A hold (plank, wall sit) only needs one frame.
        if frames.dropFirst().allSatisfy({ frame in zip(frame, frames[0]).allSatisfy { simd_distance($0, $1) < 0.0005 } }) {
            frames = [frames[0]]
        }

        return GeneratedExercise(id: id, definition: definition,
                                 animation: StickAnimation(duration: duration, frames: frames, props: props),
                                 warnings: problems.messages)
    }

    /// Loads every definition in a folder. Failures are returned per file rather than thrown.
    public static func generateAll(in folder: URL) -> [(id: String, result: Result<GeneratedExercise, Error>)] {
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == definitionExtension }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let loaded = files.map { url in
            (id: url.deletingPathExtension().lastPathComponent, definition: Result { try ExerciseDefinition.load(url) })
        }
        // Full definitions first, then variants that borrow their animation.
        var generated: [String: Result<GeneratedExercise, Error>] = [:]
        for (id, definition) in loaded {
            guard case let .success(d) = definition else {
                if case let .failure(error) = definition { generated[id] = .failure(error) }
                continue
            }
            if d.reuses == nil { generated[id] = Result { try generate(d, id: id) } }
        }
        for (id, definition) in loaded {
            guard case let .success(variant) = definition, let baseID = variant.reuses else { continue }
            generated[id] = Result {
                guard let base = try generated[baseID]?.get() else {
                    throw GeneratorError.invalid("reuses \"\(baseID)\", which doesn't exist or failed")
                }
                guard base.reusedFrom == nil else { throw GeneratorError.invalid("reuses \"\(baseID)\", which is itself a variant") }
                try validateCatalogFields(variant)
                // Animation, camera and thumbnail from the base; name and catalog fields from the variant.
                var merged = base.definition
                merged.name = variant.name
                merged.equipment = variant.equipment ?? base.definition.equipment
                merged.muscle = variant.muscle ?? base.definition.muscle
                merged.secondary = variant.secondary ?? base.definition.secondary
                merged.instructions = variant.instructions ?? base.definition.instructions
                merged.tracking = variant.tracking
                merged.camera = variant.camera ?? base.definition.camera
                merged.thumbnail = variant.thumbnail ?? base.definition.thumbnail
                return GeneratedExercise(id: id, definition: merged, animation: base.animation, warnings: [], reusedFrom: baseID)
            }
        }
        return loaded.map { ($0.id, generated[$0.id]!) }
    }

    // MARK: Poses and timeline

    static func resolvePoses(_ definition: ExerciseDefinition) throws -> [String: PoseParams] {
        var resolved: [String: PoseParams] = [:]
        let poses = definition.poses ?? [:]
        for name in poses.keys {
            var chain: [String] = []
            var current: String? = name
            while let c = current {
                guard !chain.contains(c) else { throw GeneratorError.invalid("pose \"\(name)\" extends itself in a loop") }
                guard let spec = poses[c] else { throw GeneratorError.invalid("pose \"\(chain.last ?? name)\" extends unknown pose \"\(c)\"") }
                chain.append(c)
                current = spec.extends
            }
            var state = PoseState()
            for c in chain.reversed() {
                try state.apply(poses[c]!, name: c)
            }
            resolved[name] = state.params
        }
        return resolved
    }

    static func paramsAt(_ time: Float, keys: [KeySpec], poses: [String: PoseParams], duration: Float) -> PoseParams {
        guard keys.count > 1 else { return poses[keys[0].pose]! }
        let from: Int, to: Int, start: Float, span: Float
        if let i = keys.indices.dropLast().first(where: { keys[$0].at <= time && time < keys[$0 + 1].at }) {
            from = i
            to = i + 1
            start = keys[i].at
            span = keys[i + 1].at - keys[i].at
        } else {
            // Between the last key and the first one of the next loop.
            from = keys.count - 1
            to = 0
            start = keys[from].at
            span = duration - keys[from].at + keys[0].at
        }
        var local = time - start
        if local < 0 { local += duration }
        let u = span > 0 ? min(local / span, 1) : 1
        let eased = (keys[to].ease ?? .inOut).apply(u)
        return PoseParams.mix(poses[keys[from].pose]!, poses[keys[to].pose]!, eased)
    }

    static func validateCatalogFields(_ d: ExerciseDefinition) throws {
        func check(_ value: String?, in allowed: [String], field: String) throws {
            if let value, !allowed.contains(value) {
                throw GeneratorError.invalid("\(field) \"\(value)\" isn't one of: \(allowed.joined(separator: ", "))")
            }
        }
        try check(d.equipment, in: Catalog.equipment, field: "equipment")
        try check(d.muscle, in: Catalog.muscles, field: "muscle")
        for m in d.secondary ?? [] { try check(m, in: Catalog.muscles, field: "secondary muscle") }
        try check(d.tracking, in: Catalog.tracking, field: "tracking")
    }

    // MARK: Props

    static func joint(_ name: String) throws -> Int {
        guard let j = Joint.allCases.first(where: { "\($0)" == name }) else {
            throw GeneratorError.invalid("unknown joint \"\(name)\"; use one of \(Joint.allCases.map { "\($0)" }.joined(separator: ", "))")
        }
        return j.rawValue
    }

    static func anchor(_ spec: AnchorSpec) throws -> Anchor {
        if let fixed = spec.fixed { return .fixed(fixed) }
        return .point(try joint(spec.joint ?? ""), offset: spec.offset)
    }

    static func hand(_ name: String?) throws -> (wrist: Int, elbow: Int, sign: Float) {
        switch name ?? "left" {
        case "left": (Joint.wristL.rawValue, Joint.elbowL.rawValue, 1)
        case "right": (Joint.wristR.rawValue, Joint.elbowR.rawValue, -1)
        case let other: throw GeneratorError.invalid("hand must be \"left\" or \"right\", not \"\(other)\"")
        }
    }

    static func buildProps(_ specs: [PropSpec]) throws -> [Prop] {
        var props: [Prop] = []
        for spec in specs {
            if let b = spec.barbell {
                props.append(.barbell(a: Joint.wristL.rawValue, b: Joint.wristR.rawValue, plateRadius: b.plateRadius ?? 0.225))
            }
            if let d = spec.dumbbells {
                let axis = d.axis?.value ?? [1, 0, 0]
                props.append(.dumbbell(point: Joint.wristL.rawValue, axis: axis))
                props.append(.dumbbell(point: Joint.wristR.rawValue, axis: [-axis.x, axis.y, axis.z]))
            }
            if let d = spec.dumbbell {
                let h = try hand(d.hand)
                props.append(.dumbbell(point: h.wrist, axis: d.axis?.value ?? [1, 0, 0]))
            }
            if let k = spec.kettlebell {
                let h = try hand(k.hand)
                props.append(.kettlebell(handle: h.wrist, along: h.elbow))
            }
            if let f = spec.flatHands {
                let palm = f.palm?.value ?? [0, -1, 0], fingers = f.fingers?.value ?? [0.25, 0, 1]
                guard simd_length(palm) > 0.1, simd_length(fingers) > 0.1,
                      abs(simd_dot(simd_normalize(palm), simd_normalize(fingers))) < 0.5 else {
                    throw GeneratorError.invalid("flatHands: palm and fingers must be roughly at right angles")
                }
                func mirror(_ v: SIMD3<Float>) -> SIMD3<Float> { [-v.x, v.y, v.z] }
                if f.hand == nil || f.hand == "left" {
                    props.append(.flatHand(wrist: Joint.wristL.rawValue, palm: palm, fingers: fingers))
                }
                if f.hand == nil || f.hand == "right" {
                    // A single right hand is written as given; a pair mirrors the left.
                    props.append(.flatHand(wrist: Joint.wristR.rawValue, palm: f.hand == nil ? mirror(palm) : palm,
                                           fingers: f.hand == nil ? mirror(fingers) : fingers))
                }
                if let h = f.hand, h != "left", h != "right" {
                    throw GeneratorError.invalid("flatHands hand must be \"left\" or \"right\", not \"\(h)\"")
                }
            }
            if let c = spec.cable {
                let end = try anchor(c.to)
                props.append(.link(from: .fixed(c.from.value), to: end, shape: .cylinder, width: 0.012, thickness: 0.012, color: .frame))
                props.append(.cylinder(a: c.from.value - [0.025, 0, 0], b: c.from.value + [0.025, 0, 0], radius: 0.045, color: .steel))
                if c.handle == true, case let .point(i, offset) = end {
                    let raw = c.handleAxis?.value ?? [1, 0, 0]
                    guard simd_length(raw) > 1e-4 else { throw GeneratorError.invalid("cable handleAxis must not be zero") }
                    let half = simd_normalize(raw) * 0.09
                    props.append(.link(from: .point(i, offset: offset - half), to: .point(i, offset: offset + half),
                                       shape: .capsule, width: 0.03, thickness: 0.03, color: .steel))
                }
            }
            if let b = spec.flatBench {
                props += StaticProps.flatBench(z: b.z ?? 0, height: b.height ?? 0.44, length: b.length ?? 1.2)
            }
            if let b = spec.uprightBench {
                props += StaticProps.uprightBench(z: b.z ?? 0, seatHeight: b.height ?? 0.47)
            }
            if let b = spec.inclineBench {
                props += StaticProps.inclineBench(angle: b.angle ?? 30, z: b.z ?? 0, seatHeight: b.seatHeight ?? 0.45)
            }
            if let b = spec.preacherBench {
                props += StaticProps.preacherBench(z: b.z ?? 0, seatHeight: b.height ?? 0.55)
            }
            if let b = spec.pullupBar {
                props += StaticProps.pullupBar(height: b.height ?? 2.25, z: b.z ?? 0, width: b.width ?? 1.2)
            }
            if let b = spec.dipBars {
                props += StaticProps.dipBars(height: b.height ?? 1.05, z: b.z ?? 0, gap: b.width ?? 0.55)
            }
            if let b = spec.plyoBox {
                props += StaticProps.plyoBox(height: b.height ?? 0.45, x: b.x ?? 0, z: b.z ?? 0.4)
            }
            if let a = spec.assistMachine {
                props += StaticProps.assistMachine(z: a.z ?? -0.8)
            }
            if let t = spec.cableTower {
                props += StaticProps.cableTower(x: t.x ?? 0, z: t.z ?? -0.6)
            }
            if let b = spec.box {
                props.append(.box(center: b.center.value, size: b.size.value, yaw: (b.yaw ?? 0) * .pi / 180,
                                  color: try color(b.color, default: .frame)))
            }
            if let c = spec.cylinder {
                props.append(.cylinder(a: c.a.value, b: c.b.value, radius: c.radius, color: try color(c.color, default: .steel)))
            }
            if let l = spec.link {
                let shape: LinkShape
                switch l.shape ?? "cylinder" {
                case "cylinder": shape = .cylinder
                case "capsule": shape = .capsule
                case "slab": shape = .slab
                case let other: throw GeneratorError.invalid("link shape must be cylinder, capsule or slab, not \"\(other)\"")
                }
                props.append(.link(from: try anchor(l.from), to: try anchor(l.to), shape: shape, width: l.width,
                                   thickness: l.thickness ?? l.width, color: try color(l.color, default: .frame)))
            }
            if let b = spec.attachedBox {
                props.append(.attachedBox(at: try anchor(b.at), size: b.size.value, yaw: (b.yaw ?? 0) * .pi / 180,
                                          color: try color(b.color, default: .pad)))
            }
        }
        return props
    }

    static func color(_ name: String?, default fallback: PaletteColor) throws -> PaletteColor {
        guard let name else { return fallback }
        guard let c = PaletteColor.allCases.first(where: { "\($0)" == name }) else {
            throw GeneratorError.invalid("unknown color \"\(name)\"; use one of \(PaletteColor.allCases.map { "\($0)" }.joined(separator: ", "))")
        }
        return c
    }

    // MARK: Checks

    /// How far something may dip below y = 0 before it's reported. Rounded feet resting on the floor dip slightly.
    static let floorTolerance: Float = 0.015

    static func checkFloor(_ pose: Pose, props: [Prop], time: Float, into problems: inout Problems) {
        for bone in Stickman.collisionBones {
            let low = min(pose[bone.from].y - bone.radius, pose[bone.to].y - bone.radiusTo)
            if low < -floorTolerance {
                problems.note("\(bone.from)–\(bone.to) goes through the floor", -low, at: time)
            }
        }
        for prop in props {
            switch prop {
            case let .barbell(a, b, plateRadius):
                let low = (pose.points[a].y + pose.points[b].y) / 2 - plateRadius
                if low < -0.005 { problems.note("barbell plates go through the floor", -low, at: time) }
            case let .dumbbell(point, _):
                let low = pose.points[point].y - 0.058
                if low < -0.005 { problems.note("a dumbbell goes through the floor", -low, at: time) }
            case let .kettlebell(handle, along):
                let down = simd_normalize(pose.points[handle] - pose.points[along])
                let low = (pose.points[handle] + down * 0.15).y - 0.095
                if low < -0.005 { problems.note("the kettlebell goes through the floor", -low, at: time) }
            default:
                break
            }
        }
    }
}

/// Collects the worst case of each kind of problem across all frames.
struct Problems {
    private var worst: [String: (amount: Float, time: Float)] = [:]
    private var order: [String] = []

    mutating func note(_ what: String, _ amount: Float, at time: Float) {
        if let existing = worst[what] {
            if amount > existing.amount { worst[what] = (amount, time) }
        } else {
            worst[what] = (amount, time)
            order.append(what)
        }
    }

    var messages: [String] {
        order.map { what in
            let w = worst[what]!
            return "\(what): \(String(format: "%.1f", w.amount * 100)) cm at \(String(format: "%.2f", w.time)) s"
        }
    }
}

/// Fixed equipment as `Prop`s so it's stored once in the file.
public enum StaticProps {
    /// Flat bench along z, pad top at `height`.
    public static func flatBench(z: Float, height: Float, length: Float) -> [Prop] {
        let pad: Float = 0.07
        let legZ = length / 2 - 0.12
        var props: [Prop] = [
            .box(center: [0, height - pad / 2, z], size: [0.30, pad, length], yaw: 0, color: .pad),
            .box(center: [0, 0.14, z], size: [0.06, 0.05, length - 0.24], yaw: 0, color: .frame),
        ]
        for side in [Float(1), -1] {
            props.append(.box(center: [0, (height - pad) / 2, z + side * legZ], size: [0.06, height - pad, 0.06], yaw: 0, color: .frame))
            props.append(.box(center: [0, 0.025, z + side * legZ], size: [0.50, 0.05, 0.06], yaw: 0, color: .frame))
        }
        return props
    }

    /// Adjustable bench: flat seat centred at `z`, back pad rising towards -z at `angle` degrees.
    public static func inclineBench(angle: Float, z: Float, seatHeight: Float) -> [Prop] {
        let pad: Float = 0.07
        let a = angle * .pi / 180
        let hinge = SIMD3<Float>(0, seatHeight - pad / 2, z - 0.20)
        let top = hinge + SIMD3<Float>(0, sin(a), -cos(a)) * 0.85
        return [
            .box(center: [0, seatHeight - pad / 2, z], size: [0.30, pad, 0.40], yaw: 0, color: .pad),
            .link(from: .fixed(hinge), to: .fixed(top), shape: .slab, width: 0.30, thickness: pad, color: .pad),
            .box(center: [0, (seatHeight - pad) / 2, z], size: [0.06, seatHeight - pad, 0.06], yaw: 0, color: .frame),
            .link(from: .fixed([0, 0.05, z - 0.20]), to: .fixed(hinge + SIMD3<Float>(0, sin(a), -cos(a)) * 0.45 - [0, 0.05, 0]),
                  shape: .slab, width: 0.05, thickness: 0.05, color: .frame),
            .box(center: [0, 0.025, z - 0.25], size: [0.06, 0.05, 0.95], yaw: 0, color: .frame),
            .box(center: [0, 0.025, z + 0.18], size: [0.50, 0.05, 0.06], yaw: 0, color: .frame),
            .box(center: [0, 0.025, z - 0.68], size: [0.50, 0.05, 0.06], yaw: 0, color: .frame),
        ]
    }

    /// Preacher bench: seat at `z`, sloped arm pad in front of it (towards +z).
    public static func preacherBench(z: Float, seatHeight: Float) -> [Prop] {
        let padTop = SIMD3<Float>(0, 1.05, z + 0.28)
        let padBottom = SIMD3<Float>(0, 0.80, z + 0.48)
        return [
            .box(center: [0, seatHeight - 0.035, z], size: [0.32, 0.07, 0.32], yaw: 0, color: .pad),
            .box(center: [0, (seatHeight - 0.07) / 2, z], size: [0.06, seatHeight - 0.07, 0.06], yaw: 0, color: .frame),
            .link(from: .fixed(padTop), to: .fixed(padBottom), shape: .slab, width: 0.55, thickness: 0.07, color: .pad),
            .link(from: .fixed([0, 0.05, z + 0.45]), to: .fixed((padTop + padBottom) / 2 + [0, 0, 0.06]), shape: .slab,
                  width: 0.05, thickness: 0.05, color: .frame),
            .box(center: [0, 0.025, z + 0.2], size: [0.06, 0.05, 0.70], yaw: 0, color: .frame),
            .box(center: [0, 0.025, z + 0.5], size: [0.55, 0.05, 0.06], yaw: 0, color: .frame),
            .box(center: [0, 0.025, z - 0.1], size: [0.45, 0.05, 0.06], yaw: 0, color: .frame),
        ]
    }

    /// Pull-up bar running along X at `height`, with two uprights.
    public static func pullupBar(height: Float, z: Float, width: Float) -> [Prop] {
        let half = width / 2
        var props: [Prop] = [.cylinder(a: [-half, height, z], b: [half, height, z], radius: 0.016, color: .steel)]
        for x in [half, -half] {
            props.append(.box(center: [x, (height + 0.05) / 2, z - 0.05], size: [0.06, height + 0.05, 0.06], yaw: 0, color: .frame))
            props.append(.box(center: [x, 0.025, z - 0.05], size: [0.06, 0.05, 0.9], yaw: 0, color: .frame))
        }
        return props
    }

    /// Two parallel bars along Z, `gap` apart, at `height`.
    public static func dipBars(height: Float, z: Float, gap: Float) -> [Prop] {
        var props: [Prop] = []
        for x in [gap / 2, -gap / 2] {
            props.append(.cylinder(a: [x, height, z - 0.35], b: [x, height, z + 0.35], radius: 0.022, color: .steel))
            for dz in [Float(-0.3), 0.3] {
                props.append(.box(center: [x + (x > 0 ? 0.03 : -0.03), height / 2, z + dz], size: [0.05, height, 0.05], yaw: 0, color: .frame))
            }
            props.append(.box(center: [x + (x > 0 ? 0.03 : -0.03), 0.025, z], size: [0.06, 0.05, 0.8], yaw: 0, color: .frame))
        }
        return props
    }

    /// Plyo / step-up box.
    public static func plyoBox(height: Float, x: Float, z: Float) -> [Prop] {
        [.box(center: [x, height / 2, z], size: [0.6, height, 0.45], yaw: 0, color: .pad)]
    }

    /// Cable tower: two uprights, top beam and a weight stack. Pulleys come from `cable` props.
    public static func cableTower(x: Float, z: Float) -> [Prop] {
        [
            .box(center: [x - 0.25, 1.1, z], size: [0.07, 2.2, 0.07], yaw: 0, color: .frame),
            .box(center: [x + 0.25, 1.1, z], size: [0.07, 2.2, 0.07], yaw: 0, color: .frame),
            .box(center: [x, 2.2, z], size: [0.6, 0.07, 0.07], yaw: 0, color: .frame),
            .box(center: [x, 0.025, z], size: [0.7, 0.05, 0.5], yaw: 0, color: .frame),
            .box(center: [x, 0.35, z - 0.04], size: [0.28, 0.55, 0.14], yaw: 0, color: .accent),
            .cylinder(a: [x - 0.12, 0.65, z - 0.04], b: [x - 0.12, 2.15, z - 0.04], radius: 0.01, color: .steel),
            .cylinder(a: [x + 0.12, 0.65, z - 0.04], b: [x + 0.12, 2.15, z - 0.04], radius: 0.01, color: .steel),
        ]
    }

    /// Assisted pull-up / dip machine. The knee pad hangs off the left knee (centred between both knees)
    /// and a lever runs from a pivot low on the column up to its underside, so the pad lifts with the body.
    public static func assistMachine(z: Float) -> [Prop] {
        let knee = Joint.kneeL.rawValue
        let padOffset = SIMD3<Float>(-0.09, -0.085, -0.13)   // under the knees and shins, which point back
        return [
            .box(center: [0, 1.1, z], size: [0.08, 2.2, 0.08], yaw: 0, color: .frame),           // column
            .box(center: [0, 0.025, z + 0.3], size: [0.7, 0.05, 1.0], yaw: 0, color: .frame),     // base
            .box(center: [0, 0.42, z - 0.11], size: [0.30, 0.55, 0.13], yaw: 0, color: .accent),  // weight stack
            .cylinder(a: [-0.11, 0.70, z - 0.11], b: [-0.11, 1.9, z - 0.11], radius: 0.01, color: .steel),
            .cylinder(a: [0.11, 0.70, z - 0.11], b: [0.11, 1.9, z - 0.11], radius: 0.01, color: .steel),
            .attachedBox(at: .point(knee, offset: padOffset), size: [0.40, 0.05, 0.34], yaw: 0, color: .pad),
            .link(from: .fixed([0, 0.42, z + 0.05]), to: .point(knee, offset: padOffset + [0, -0.03, -0.12]),
                  shape: .slab, width: 0.07, thickness: 0.05, color: .frame),                    // lever
            .box(center: [0, 0.42, z + 0.05], size: [0.16, 0.08, 0.08], yaw: 0, color: .steel),   // pivot
        ]
    }

    /// Upright bench: seat centred at `z`, back pad behind it.
    public static func uprightBench(z: Float, seatHeight: Float) -> [Prop] {
        let seat: Float = 0.07
        let seatY = seatHeight - seat / 2
        return [
            .box(center: [0, seatY, z + 0.02], size: [0.32, seat, 0.40], yaw: 0, color: .pad),
            .box(center: [0, 0.93, z - 0.25], size: [0.30, 0.78, 0.07], yaw: 0, color: .pad),
            .box(center: [0, seatY / 2, z + 0.02], size: [0.06, seatY, 0.06], yaw: 0, color: .frame),
            .box(center: [0, 0.50, z - 0.31], size: [0.05, 1.0, 0.05], yaw: 0, color: .frame),
            .box(center: [0, 0.025, z], size: [0.06, 0.05, 0.78], yaw: 0, color: .frame),
            .box(center: [0, 0.025, z + 0.33], size: [0.52, 0.05, 0.06], yaw: 0, color: .frame),
            .box(center: [0, 0.025, z - 0.33], size: [0.52, 0.05, 0.06], yaw: 0, color: .frame),
        ]
    }
}

/// What the app reads to list exercises without opening every .stk file.
public struct CatalogEntry: Codable, Sendable {
    public var id: String
    public var name: String
    public var equipment: String
    public var muscle: String
    public var secondary: [String]
    public var instructions: [String]
    public var tracking: String
    public var file: String
    public var bytes: Int
    public var duration: Float
    public var thumbnail: Float
    /// Radians.
    public var cameraYaw: Float
    public var cameraPitch: Float

    public init(_ exercise: GeneratedExercise, file: String, bytes: Int) {
        let d = exercise.definition
        id = exercise.id
        name = d.name
        equipment = d.equipment ?? "other"
        muscle = d.muscle ?? "full_body"
        secondary = d.secondary ?? []
        instructions = d.instructions ?? []
        tracking = d.tracking ?? "weightReps"
        self.file = file
        self.bytes = bytes
        duration = exercise.animation.duration
        thumbnail = d.thumbnail ?? exercise.animation.duration * 0.45
        cameraYaw = (d.camera?.yaw ?? 40) * .pi / 180
        cameraPitch = (d.camera?.pitch ?? 11.5) * .pi / 180
    }
}

/// Default locations, found from the source tree so tools work from any working directory.
public enum RepoPaths {
    /// Pass `#filePath` from a file in `StickKit/Sources/<target>/` or `StickKit/Tests/<target>/`.
    public static func root(from filePath: String) -> URL {
        var url = URL(fileURLWithPath: filePath)
        for _ in 0..<4 { url.deleteLastPathComponent() }
        return url
    }

    public static func definitions(from filePath: String) -> URL {
        root(from: filePath).appendingPathComponent("Exercises/Definitions", isDirectory: true)
    }

    public static func baked(from filePath: String) -> URL {
        root(from: filePath).appendingPathComponent("Exercises/Baked", isDirectory: true)
    }
}
