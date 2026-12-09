import Foundation
import simd

/// An exercise as written in `Exercises/Definitions/*.json5`.
///
/// Coordinates are metres with x = the figure's left, y = up, z = the way it faces.
/// Angles are degrees. Anything given for the left side is mirrored to the right
/// unless a `…R` override is given (overrides are used exactly as written, not mirrored).
public struct ExerciseDefinition: Decodable, Sendable {
    public var name: String
    /// One of `Catalog.equipment`.
    public var equipment: String?
    /// Primary muscle, one of `Catalog.muscles`.
    public var muscle: String?
    /// Other muscles worked, from `Catalog.muscles`.
    public var secondary: [String]?
    /// Short how-to steps shown in the app.
    public var instructions: [String]?
    /// How sets are logged, one of `Catalog.tracking`. Defaults to "weightReps".
    public var tracking: String?
    /// Moment of the rep (seconds) used for the list thumbnail. Defaults to 45 % of the duration.
    public var thumbnail: Float?
    /// Starting camera angle for the app and snapshots, in degrees. Defaults to yaw 40 (front-left
    /// three-quarter), pitch 11. Lying exercises usually read better from the side (yaw ~70–90).
    public var camera: CameraSpec?
    /// Use another exercise's animation (and camera) instead of defining poses, e.g. "pull-up" for
    /// a weighted or assisted pull-up. Only the catalog fields are needed then.
    public var reuses: String?
    /// Seconds for one rep, including pauses.
    public var duration: Float?
    /// Evenly spaced frames stored in the file. Defaults to 30 per second of rep (`SecondaryMotion.samplesPerSecond`).
    public var samples: Int?
    public var props: [PropSpec]?
    public var poses: [String: PoseSpec]?
    /// Which pose to be in when. Wraps from the last key back to the first.
    public var timeline: [KeySpec]?

    public static func load(_ url: URL) throws -> ExerciseDefinition {
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        return try decoder.decode(Self.self, from: Data(contentsOf: url))
    }
}

public struct KeySpec: Decodable, Sendable {
    public var at: Float
    public var pose: String
    /// How to move into this key from the previous one. Defaults to `inOut`.
    public var ease: Ease?
}

public enum Ease: String, Decodable, Sendable {
    case linear, inOut, `in`, out

    func apply(_ t: Float) -> Float {
        switch self {
        case .linear: t
        case .inOut: smootherstep(t)
        case .in: t * t
        case .out: 1 - (1 - t) * (1 - t)
        }
    }
}

/// A key pose. Every field is optional: unset fields come from `extends`, or from a neutral standing pose.
public struct PoseSpec: Decodable, Sendable {
    /// Another pose in this file to start from.
    public var extends: String?
    /// Point midway between the hip joints.
    public var hips: Vec3?
    /// Torso pitch: 0 upright, +90 lying face down (head towards +z), -90 lying face up (head towards -z).
    public var torso: Float?
    /// Upper-back bend over the lower back, at the mid-back: positive rounds forward (a crunch's curl),
    /// negative arches. `torso` is then the lower back's pitch. Defaults to 0, a straight back.
    public var spine: Float?
    /// Head pitch relative to the upper torso; positive tips the chin down.
    public var head: Float?
    /// Both shoulder blades, [up, forward] in metres from rest: [0.05, 0] is a shrug, [0, -0.035]
    /// squeezes them together (end of a row), [0, 0.045] spreads them (top of a push-up). Mirrored
    /// to the right unless `scapulaR` is set.
    public var scapula: [Float]?
    public var scapulaR: [Float]?
    /// Left ankle target. Setting it without `toe` points the foot forward from the new spot.
    public var ankle: Vec3?
    public var toe: Vec3?
    public var ankleR: Vec3?
    public var toeR: Vec3?
    /// Direction the left knee bends towards (world space).
    public var knees: Vec3?
    /// Left hand by target, solved with IK. Use this or `arm`.
    public var hand: HandSpec?
    public var handR: HandSpec?
    /// Left arm by angles (no IK). Use this or `hand`.
    public var arm: ArmSpec?
    public var armR: ArmSpec?
    /// Direction the left elbow bends towards, in torso space [out, up, forward]. Used with `hand`.
    public var elbows: Vec3?
}

/// Exactly one of these.
public struct CameraSpec: Decodable, Sendable {
    /// Degrees around the figure: 0 straight in front, 90 from its left side, -90 from its right.
    public var yaw: Float?
    /// Degrees above the floor plane.
    public var pitch: Float?
}

public struct HandSpec: Decodable, Sendable {
    /// World position.
    public var world: Vec3?
    /// Relative to the chest joint, in torso space [out, up, forward]. Follows the torso as it moves.
    public var chest: Vec3?
}

public struct ArmSpec: Decodable, Sendable {
    /// Upper-arm direction in torso space [out, up, forward].
    public var dir: Vec3
    /// Elbow bend in degrees: 0 straight.
    public var bend: Float
    /// Direction the forearm swings towards as the elbow bends, in torso space. Defaults to forward.
    public var toward: Vec3?
}

/// Exactly one field per entry, e.g. `{ barbell: {} }` or `{ flatBench: { z: -0.25 } }`.
public struct PropSpec: Decodable, Sendable {
    // Held equipment
    /// Bar through both hands.
    public var barbell: BarbellSpec?
    /// One dumbbell in each hand.
    public var dumbbells: DumbbellSpec?
    /// Single dumbbell in one hand.
    public var dumbbell: SingleDumbbellSpec?
    public var kettlebell: KettlebellSpec?
    /// Open, flat hands instead of fists, for hands pressing on the floor or a bench, or a fingertip
    /// front rack. Directions for the left hand; mirrored for the right unless `hand` picks one.
    public var flatHands: FlatHandsSpec?
    /// Cable from a fixed pulley to a hand (or any anchor), with the pulley wheel drawn.
    public var cable: CableSpec?

    // Fixed equipment kits
    public var flatBench: BenchSpec?
    public var uprightBench: BenchSpec?
    public var inclineBench: InclineBenchSpec?
    public var preacherBench: BenchSpec?
    public var pullupBar: BarSpec?
    public var dipBars: BarSpec?
    public var plyoBox: PlyoBoxSpec?
    public var cableTower: CableTowerSpec?
    /// Assisted pull-up / dip machine: frame and weight stack behind, and a knee pad on a lever that
    /// rides up and down under the knees (kneel with shins level behind you).
    public var assistMachine: AssistMachineSpec?

    // Building blocks
    public var box: BoxSpec?
    public var cylinder: CylinderSpec?
    /// Something stretched between two anchors (fixed points or joints): levers, pads, rails, ropes.
    public var link: LinkSpec?
    /// Box that moves with a joint: a sled, a roller pad, a machine handle.
    public var attachedBox: AttachedBoxSpec?
}

/// Either `[x, y, z]` (fixed in the world) or `{ joint: "wristL", offset: [x, y, z] }` (moves with the joint).
public struct AnchorSpec: Decodable, Sendable {
    public var fixed: SIMD3<Float>?
    public var joint: String?
    public var offset: SIMD3<Float>

    private enum Keys: String, CodingKey { case joint, offset }

    public init(from decoder: Decoder) throws {
        if let v = try? decoder.singleValueContainer().decode(Vec3.self) {
            fixed = v.value
            joint = nil
            offset = .zero
            return
        }
        let c = try decoder.container(keyedBy: Keys.self)
        fixed = nil
        joint = try c.decode(String.self, forKey: .joint)
        offset = try c.decodeIfPresent(Vec3.self, forKey: .offset)?.value ?? .zero
    }
}

public struct SingleDumbbellSpec: Decodable, Sendable {
    /// "left" or "right". Defaults to left.
    public var hand: String?
    public var axis: Vec3?
}

public struct FlatHandsSpec: Decodable, Sendable {
    /// Way the palm faces. Defaults to [0, -1, 0]: flat on the floor.
    public var palm: Vec3?
    /// Way the fingers point. Defaults to [0.25, 0, 1]: forward, turned out a little.
    public var fingers: Vec3?
    /// "left" or "right" for one hand only; both when unset.
    public var hand: String?
}

public struct KettlebellSpec: Decodable, Sendable {
    /// "left" or "right". For two-handed holds put both hands on the same spot and use left.
    public var hand: String?
}

public struct CableSpec: Decodable, Sendable {
    /// Pulley position.
    public var from: Vec3
    /// Usually `{ joint: "wristL" }`.
    public var to: AnchorSpec
    /// Draw a short straight handle bar at the hand end. Defaults to false.
    public var handle: Bool?
    /// World direction the handle bar runs, which sets the grip: [1, 0, 0] (the default) side to side,
    /// [0, 1, 0] upright for a neutral grip, palms facing in.
    public var handleAxis: Vec3?
}

public struct InclineBenchSpec: Decodable, Sendable {
    /// Back pad angle above horizontal. 0 is flat, 90 upright. Defaults to 30.
    public var angle: Float?
    /// z of the seat centre. The back pad rises towards -z.
    public var z: Float?
    public var seatHeight: Float?
}

public struct BarSpec: Decodable, Sendable {
    public var height: Float?
    public var z: Float?
    /// Pull-up bar: length. Dip bars: gap between the two bars.
    public var width: Float?
}

public struct PlyoBoxSpec: Decodable, Sendable {
    public var height: Float?
    public var z: Float?
    public var x: Float?
}

public struct AssistMachineSpec: Decodable, Sendable {
    /// z of the machine's column behind the athlete. Defaults to -0.8.
    public var z: Float?
}

public struct CableTowerSpec: Decodable, Sendable {
    /// Where the tower stands. Towers are 2.2 m tall frames with a weight stack.
    public var x: Float?
    public var z: Float?
}

public struct LinkSpec: Decodable, Sendable {
    public var from: AnchorSpec
    public var to: AnchorSpec
    /// "cylinder" (default), "capsule" or "slab".
    public var shape: String?
    /// Diameter for cylinder/capsule; side-to-side width for slab.
    public var width: Float
    /// Slab only. Defaults to `width`.
    public var thickness: Float?
    public var color: String?
}

public struct AttachedBoxSpec: Decodable, Sendable {
    public var at: AnchorSpec
    public var size: Vec3
    public var yaw: Float?
    public var color: String?
}

public struct BarbellSpec: Decodable, Sendable {
    /// 0.225 for full plates (deadlift height), smaller for curls and presses.
    public var plateRadius: Float?
}

/// Allowed values for the catalog fields, matching the filters in the app.
public enum Catalog {
    public static let equipment = ["barbell", "dumbbell", "kettlebell", "machine", "cable", "bodyweight", "plate", "band", "other"]
    public static let muscles = ["abdominals", "abductors", "adductors", "biceps", "calves", "chest", "forearms", "glutes",
                                 "hamstrings", "lats", "lower_back", "quadriceps", "shoulders", "traps", "triceps",
                                 "upper_back", "full_body"]
    /// weightReps: kg × reps. reps: bodyweight reps. weightedReps: bodyweight + added kg × reps. duration: seconds.
    /// assistedReps: bodyweight − assistance kg × reps. distanceDuration: distance + time.
    public static let tracking = ["weightReps", "reps", "weightedReps", "assistedReps", "duration", "distanceDuration"]
}

public struct DumbbellSpec: Decodable, Sendable {
    /// Handle direction for the left hand (mirrored for the right). Defaults to [1, 0, 0].
    public var axis: Vec3?
}

public struct BenchSpec: Decodable, Sendable {
    /// Centre of the bench along z.
    public var z: Float?
    /// Height of the pad top.
    public var height: Float?
    public var length: Float?
}

public struct BoxSpec: Decodable, Sendable {
    public var center: Vec3
    public var size: Vec3
    public var yaw: Float?
    /// One of body, head, accent, steel, frame, pad.
    public var color: String?
}

public struct CylinderSpec: Decodable, Sendable {
    public var a: Vec3
    public var b: Vec3
    public var radius: Float
    public var color: String?
}

/// `[x, y, z]` in a definition file.
public struct Vec3: Decodable, Sendable {
    public var value: SIMD3<Float>

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let numbers = try container.decode([Float].self)
        guard numbers.count == 3 else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "expected [x, y, z]")
        }
        value = SIMD3(numbers[0], numbers[1], numbers[2])
    }
}
