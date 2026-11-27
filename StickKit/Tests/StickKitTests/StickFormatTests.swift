import Foundation
import simd
@testable import StickAuthoring
import StickKit
import Testing

/// Every definition in Exercises/Definitions, generated fresh.
private let generated: [(id: String, result: Result<GeneratedExercise, Error>)] =
    Generator.generateAll(in: RepoPaths.definitions(from: #filePath))

private func exercise(_ id: String) throws -> GeneratedExercise {
    let entry = try #require(generated.first { $0.id == id }, "no definition named \(id)")
    return try entry.result.get()
}

@Suite("StickAnimation format")
struct StickFormatTests {
    @Test func squatRoundTripsToTheMillimetre() throws {
        let squat = try exercise("back-squat").animation
        let decoded = try StickAnimation(data: squat.encoded())
        #expect(decoded.frames.count == squat.frames.count)
        #expect(decoded.pointCount == squat.pointCount)
        #expect(abs(decoded.duration - squat.duration) < 0.001)
        #expect(decoded.props == squat.props)
        for (a, b) in zip(decoded.frames.joined(), squat.frames.joined()) {
            #expect(simd_distance(a, b) < 0.001)
        }
    }

    @Test func everyPropKindRoundTrips() throws {
        let frame = Array(repeating: SIMD3<Float>(0.1, 0.2, 0.3), count: 20)
        let original = StickAnimation(duration: 1.5, frames: [frame, frame], props: [
            .barbell(a: 6, b: 9, plateRadius: 0.2),
            .dumbbell(point: 19, axis: [0, 0, 1]),
            .box(center: [0, 0.45, -0.1], size: [0.3, 0.07, 1.2], yaw: 0.5, color: .pad),
            .cylinder(a: [-1, 2, 0], b: [1, 2, 0], radius: 0.02, color: .steel),
        ])
        let decoded = try StickAnimation(data: original.encoded())
        #expect(decoded.pointCount == 20)
        guard decoded.props.count == 4 else { Issue.record("expected 4 props"); return }
        #expect(decoded.props[0] == .barbell(a: 6, b: 9, plateRadius: 0.2))
        if case let .dumbbell(point, axis) = decoded.props[1] {
            #expect(point == 19)
            #expect(simd_distance(axis, [0, 0, 1]) < 0.01)
        } else { Issue.record("dumbbell") }
        if case let .box(center, size, yaw, color) = decoded.props[2] {
            #expect(simd_distance(center, [0, 0.45, -0.1]) < 0.001)
            #expect(simd_distance(size, [0.3, 0.07, 1.2]) < 0.001)
            #expect(abs(yaw - 0.5) < 0.0002)
            #expect(color == .pad)
        } else { Issue.record("box") }
        if case let .cylinder(a, b, radius, color) = decoded.props[3] {
            #expect(simd_distance(a, [-1, 2, 0]) < 0.001)
            #expect(simd_distance(b, [1, 2, 0]) < 0.001)
            #expect(abs(radius - 0.02) < 0.001)
            #expect(color == .steel)
        } else { Issue.record("cylinder") }
    }

    @Test func linkAttachedBoxAndKettlebellRoundTrip() throws {
        let frame = Array(repeating: SIMD3<Float>(0.1, 0.2, 0.3), count: Joint.allCases.count)
        let props: [Prop] = [
            .link(from: .fixed([0, 2.1, 0.5]), to: .point(6, offset: [-0.1, 0, 0.02]), shape: .slab, width: 0.3, thickness: 0.07, color: .pad),
            .attachedBox(at: .point(12, offset: [0, 0.05, 0.1]), size: [0.4, 0.05, 0.3], yaw: -0.25, color: .accent),
            .kettlebell(handle: 6, along: 5),
            .flatHand(wrist: 6, palm: [0, -1, 0], fingers: [0, 0, 1]),
        ]
        let decoded = try StickAnimation(data: StickAnimation(duration: 2, frames: [frame], props: props).encoded())
        #expect(decoded.props == props)
    }

    @Test func rejectsDamagedFiles() throws {
        var data = try exercise("back-squat").animation.encoded()
        #expect(throws: StickFormatError.truncated) { try StickAnimation(data: data.prefix(data.count - 1)) }
        #expect(throws: StickFormatError.trailingBytes(1)) { try StickAnimation(data: data + [0]) }
        data[0] = UInt8(ascii: "X")
        #expect(throws: StickFormatError.badMagic) { try StickAnimation(data: data) }
    }
}

@Suite("Every exercise definition")
struct DefinitionTests {
    static let ids = generated.map(\.id)

    @Test func thereAreDefinitions() {
        #expect(generated.count >= 5)
    }

    @Test(arguments: ids)
    func generatesWithoutWarnings(id: String) throws {
        let e = try exercise(id)
        #expect(e.warnings.isEmpty, "\(e.warnings)")
    }

    @Test(arguments: ids)
    func fitsTheSizeBudget(id: String) throws {
        // 24 frames of 19 joints plus a moving prop point or two.
        #expect(try exercise(id).animation.encoded().count < 3 * 1024 + 256)
    }

    /// Splines move each joint on its own, so limbs could stretch between samples. Keep it under 2 %.
    @Test(arguments: ids)
    func limbsKeepTheirLengthDuringPlayback(id: String) throws {
        let animation = try exercise(id).animation
        let limbs: [(Joint, Joint, Float)] = [
            (.hipL, .kneeL, Body.thigh), (.kneeL, .ankleL, Body.shin),
            (.hipR, .kneeR, Body.thigh), (.kneeR, .ankleR, Body.shin),
            (.shoulderL, .elbowL, Body.upperArm), (.elbowL, .wristL, Body.forearm),
            (.shoulderR, .elbowR, Body.upperArm), (.elbowR, .wristR, Body.forearm),
        ]
        var worst: Float = 0
        for i in 0..<300 {
            let pose = animation.pose(at: Double(i) / 300 * Double(animation.duration))
            for (a, b, length) in limbs {
                worst = max(worst, abs(simd_distance(pose[a], pose[b]) - length) / length)
            }
        }
        #expect(worst < 0.02, "worst stretch \(worst * 100) %")
    }

    @Test(arguments: ids)
    func baselineIsPlayableAndLoops(id: String) throws {
        let animation = try exercise(id).animation
        for (a, b) in zip(animation.points(at: Double(animation.duration)), animation.frames[0]) {
            #expect(simd_distance(a, b) < 1e-4)
        }
    }
}

@Suite("Specific exercises")
struct ExerciseTests {
    @Test func squatFeetStayPlantedAndBottomIsBelowParallel() throws {
        let squat = try exercise("back-squat").animation
        let ankle = squat.frames[0][Joint.ankleL.rawValue]
        for frame in squat.frames {
            #expect(simd_distance(frame[Joint.ankleL.rawValue], ankle) < 0.001)
        }
        let lowest = squat.frames.min { $0[Joint.hipL.rawValue].y < $1[Joint.hipL.rawValue].y }!
        #expect(lowest[Joint.hipL.rawValue].y < lowest[Joint.kneeL.rawValue].y)
    }

    /// The bar as drawn (after the fists close around it) starts on the floor and never sinks into it.
    @Test func deadliftBarRestsOnTheFloorAndNeverSinks() throws {
        let deadlift = try exercise("deadlift").animation
        /// Height of the plates' centres: plates are the 0.225 m-radius cylinders.
        func barHeight(_ time: Double) -> Float {
            let plates = deadlift.scene(named: "deadlift", at: time).shapes
                .filter { $0.kind == .cylinder && abs($0.half.x - 0.225) < 0.001 }
            return plates.map(\.center.y).reduce(0, +) / Float(max(plates.count, 1))
        }
        #expect(abs(barHeight(0) - 0.225) < 0.01)
        for i in 0..<300 {
            #expect(barHeight(Double(i) / 300 * Double(deadlift.duration)) > 0.225 - 0.002)
        }
    }

    @Test func plankIsStoredAsOneFrame() throws {
        let plank = try exercise("plank").animation
        #expect(plank.frames.count == 1)
        #expect(plank.encoded().count < 200)
    }

    @Test func curlElbowsStayNearTheSides() throws {
        let curl = try exercise("dumbbell-curl").animation
        let elbows = curl.frames.map { $0[Joint.elbowL.rawValue] }
        let spread = zip(elbows, elbows.dropFirst()).map { simd_distance($0, $1) }.reduce(0, +)
        #expect(spread < 0.5, "elbow travelled \(spread) m over the rep")
    }
}

@Suite("Generator")
struct GeneratorTests {
    private func definition(_ json: String) throws -> ExerciseDefinition {
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        return try decoder.decode(ExerciseDefinition.self, from: Data(json.utf8))
    }

    @Test func unreachableHandIsReported() throws {
        let d = try definition("""
        { name: "Reach", duration: 1, poses: { a: { hand: { world: [0.2, 3.0, 0] } } }, timeline: [{ at: 0, pose: "a" }] }
        """)
        let e = try Generator.generate(d, id: "reach")
        #expect(e.warnings.contains { $0.hasPrefix("left hand can't reach") })
    }

    @Test func unknownPoseAndBadTimelineAreErrors() throws {
        let unknown = try definition("""
        { name: "X", duration: 1, poses: { a: {} }, timeline: [{ at: 0, pose: "b" }] }
        """)
        #expect(throws: GeneratorError.self) { try Generator.generate(unknown, id: "x") }

        let backwards = try definition("""
        { name: "X", duration: 1, poses: { a: {} }, timeline: [{ at: 0.5, pose: "a" }, { at: 0.2, pose: "a" }] }
        """)
        #expect(throws: GeneratorError.self) { try Generator.generate(backwards, id: "x") }

        let loop = try definition("""
        { name: "X", duration: 1, poses: { a: { extends: "b" }, b: { extends: "a" } }, timeline: [{ at: 0, pose: "a" }] }
        """)
        #expect(throws: GeneratorError.self) { try Generator.generate(loop, id: "x") }
    }

    @Test func extendsInheritsAndOverrides() throws {
        let d = try definition("""
        { name: "X", duration: 1,
          poses: { a: { torso: 30, head: 10 }, b: { extends: "a", head: -5 } },
          timeline: [{ at: 0, pose: "b" }] }
        """)
        let b = try #require(try Generator.resolvePoses(d)["b"])
        let degree = Float.pi / 180
        let torsoError = abs(b.torso - 30 * degree)
        let headError = abs(b.head + 5 * degree)
        #expect(torsoError < 1e-5)
        #expect(headError < 1e-5)
    }
}

@Suite("IK")
struct IKTests {
    @Test func twoBoneKeepsLengthsAndBendsTowardThePole() {
        let root = SIMD3<Float>(0, 1.4, 0), target = SIMD3<Float>(0.2, 1.0, 0.25)
        let joint = IK.twoBone(root: root, target: target, upper: 0.27, lower: 0.25, pole: [0, 0, -1])
        #expect(abs(simd_distance(root, joint) - 0.27) < 1e-4)
        #expect(abs(simd_distance(joint, target) - 0.25) < 1e-4)
        #expect(joint.z < (root.z + target.z) / 2)
    }

    @Test func outOfReachStretchesStraight() {
        let joint = IK.twoBone(root: .zero, target: [0, 0, 2], upper: 0.3, lower: 0.3, pole: [0, 1, 0])
        #expect(abs(joint.z - 0.3) < 0.01)
        #expect(abs(joint.y) < 0.01)
    }
}
