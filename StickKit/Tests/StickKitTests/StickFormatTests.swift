import Foundation
import simd
@testable import StickAuthoring
@testable import StickKit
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

    @Test func writesCompressedVersion3() throws {
        let squat = try exercise("back-squat").animation
        let data = squat.encoded()
        #expect(data[4] == 3)
        // Point-major second-order deltas + DEFLATE: well under a quarter of the plain positions.
        #expect(data.count < squat.frames.count * squat.pointCount * 6 / 4)
    }

    @Test func readsVersion2Files() throws {
        // Version 2: plain positions, no compression. One frame, 19 points, 3 s, no props.
        var bytes: [UInt8] = Array("STK1".utf8) + [2, 19, 1, 0, 0xB8, 0x0B, 0]
        for j in 0..<19 {
            for mm: Int16 in [Int16(j * 10), 1000, -5] {
                let u = UInt16(bitPattern: mm)
                bytes += [UInt8(u & 0xFF), UInt8(u >> 8)]
            }
        }
        let animation = try StickAnimation(data: Data(bytes))
        #expect(animation.frames.count == 1)
        #expect(abs(animation.duration - 3) < 0.001)
        #expect(simd_distance(animation.frames[0][3], [0.03, 1, -0.005]) < 1e-6)
    }

    @Test func rejectsFrameDataThatUnpacksToTheWrongSize() throws {
        // Same file, but the header claims one frame fewer than the compressed block holds.
        var data = try exercise("back-squat").animation.encoded()
        let frames = UInt16(data[6]) | UInt16(data[7]) << 8
        data[6] = UInt8((frames - 1) & 0xFF)
        data[7] = UInt8((frames - 1) >> 8)
        #expect(throws: StickFormatError.badFrameData) { try StickAnimation(data: data) }
    }

    @Test func rejectsIncompleteOversizedAndImplausibleFrameBlocks() throws {
        let squat = try exercise("back-squat").animation
        let packed = StickAnimation.packFrames(squat.frames, pointCount: squat.pointCount)
        // Cut short: the stream ends before all the frames.
        #expect(throws: StickFormatError.badFrameData) {
            try StickAnimation.unpackFrames(packed.prefix(packed.count / 2), frameCount: squat.frames.count, pointCount: squat.pointCount)
        }
        // More data than the header says.
        #expect(throws: StickFormatError.badFrameData) {
            try StickAnimation.unpackFrames(packed, frameCount: squat.frames.count - 1, pointCount: squat.pointCount)
        }
        // A header no 3-byte DEFLATE stream could fill is refused before anything is allocated.
        #expect(throws: StickFormatError.badFrameData) {
            try StickAnimation.unpackFrames(Data([1, 2, 3]), frameCount: Int(UInt16.max), pointCount: 255)
        }
    }

    /// Written out by hand, so an encoder and decoder that share a mistake can't both pass.
    @Test func version3MatchesAHandBuiltFixture() throws {
        // Point 0's x wraps past ±32 767 mm between frames; every other value moves 3 mm a frame.
        func mm(_ f: Int, _ j: Int, _ a: Int) -> Int16 {
            if j == 0 && a == 0 { return [32000, -32000, 0][f] }
            return Int16(j * 10 + a * 1000 + f * 3)
        }
        let frames = (0..<3).map { f in
            (0..<19).map { j in SIMD3<Float>(Float(mm(f, j, 0)), Float(mm(f, j, 1)), Float(mm(f, j, 2))) / 1000 }
        }
        // Residuals, point-major, then axis, then frame: first value, then change, then change in speed.
        // −32000 − 32000 wraps to 1536; 0 − (2 × −32000 − 32000) wraps to 30464.
        var residuals: [Int16] = []
        for j in 0..<19 {
            for a in 0..<3 {
                residuals += j == 0 && a == 0 ? [32000, 1536, 30464] : [mm(0, j, a), 3, 0]
            }
        }
        let raw = Data(residuals.flatMap { r -> [UInt8] in
            let u = UInt16(bitPattern: r)
            return [UInt8(u & 0xFF), UInt8(u >> 8)]
        })
        // The encoder writes exactly these residuals …
        let packed = StickAnimation.packFrames(frames, pointCount: 19)
        #expect(try (packed as NSData).decompressed(using: .zlib) as Data == raw)
        // … and the decoder turns them back into the same millimetres.
        let compressed = try (raw as NSData).compressed(using: .zlib) as Data
        let decoded = try StickAnimation.unpackFrames(compressed, frameCount: 3, pointCount: 19)
        for f in 0..<3 {
            for j in 0..<19 {
                #expect(simd_distance(decoded[f][j], frames[f][j]) < 1e-6)
            }
        }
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
        // 30 frames a second of 19 joints (plus a prop point or two), delta-coded and compressed.
        #expect(try exercise(id).animation.encoded().count < 2 * 1024)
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

    /// The head spring runs for a couple of reps before recording, so the last frame flows into the first
    /// like any other pair of frames.
    @Test(arguments: ids)
    func loopSeamIsAsSmoothAsTheRest(id: String) throws {
        let frames = try exercise(id).animation.frames
        guard frames.count > 2 else { return }
        func step(_ i: Int) -> Float {
            zip(frames[i], frames[(i + 1) % frames.count]).map { simd_distance($0, $1) }.max()!
        }
        let seam = step(frames.count - 1)
        let largest = (0..<frames.count - 1).map(step).max()!
        #expect(seam <= largest * 1.5 + 0.001, "seam \(seam) m vs largest step \(largest) m")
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

    @Test func durationsAndSampleCountsTheFileCantHoldAreErrors() throws {
        for bad in ["duration: 0.0004", "duration: 70", "duration: 1, samples: 0", "duration: 1, samples: 70000"] {
            let d = try definition("{ name: \"X\", \(bad), poses: { a: {} }, timeline: [{ at: 0, pose: \"a\" }] }")
            #expect(throws: GeneratorError.self) { try Generator.generate(d, id: "x") }
        }
    }

    /// An arm that switches between a hand target and an angle stays on time, so it can't snap.
    @Test func armsThatMixHandAndAngleKeysAreNotDelayed() throws {
        // b → c is angle to angle (0.3–0.7 s), so a delay that only checked the two neighbouring keys would kick in
        // there and snap at both ends.
        let d = try definition("""
        { name: "Mixed", duration: 1,
          poses: { a: { hand: { world: [0.3, 1.2, 0.3] } },
                   b: { arm: { dir: [0.1, -1, 0.2], bend: 30, toward: [0, 0, 1] } },
                   c: { arm: { dir: [0.1, 0, 1], bend: 10, toward: [0, 1, 0] } } },
          timeline: [{ at: 0, pose: "a" }, { at: 0.3, pose: "b" }, { at: 0.7, pose: "c" }] }
        """)
        let poses = try Generator.resolvePoses(d)
        let keys = try #require(d.timeline)
        for i in 0..<100 {
            let t = Float(i) / 100
            let delayed = Solver.solve(SecondaryMotion.layered(t, keys: keys, poses: poses, duration: 1)).pose
            let onTime = Solver.solve(Generator.paramsAt(t, keys: keys, poses: poses, duration: 1)).pose
            #expect(simd_distance(delayed[.wristL], onTime[.wristL]) < 1e-5)
        }
    }

    /// An arm placed by angle in every key does trail.
    @Test func armsPlacedByAngleInEveryKeyTrail() throws {
        let d = try definition("""
        { name: "Swing", duration: 1,
          poses: { a: { arm: { dir: [0.1, -1, 0], bend: 10, toward: [0, 0, 1] } }, b: { arm: { dir: [0.1, 0, 1], bend: 10, toward: [0, 1, 0] } } },
          timeline: [{ at: 0, pose: "a" }, { at: 0.5, pose: "b" }] }
        """)
        let poses = try Generator.resolvePoses(d)
        let keys = try #require(d.timeline)
        let gaps = (0..<100).map { i in
            let t = Float(i) / 100
            let delayed = Solver.solve(SecondaryMotion.layered(t, keys: keys, poses: poses, duration: 1)).pose
            let onTime = Solver.solve(Generator.paramsAt(t, keys: keys, poses: poses, duration: 1)).pose
            return simd_distance(delayed[.wristL], onTime[.wristL])
        }
        #expect(gaps.max()! > 0.01)
    }

    /// Even a very short rep gets a full warm-up, so the head's last frame flows into its first.
    @Test func headSpringIsPeriodicForShortReps() throws {
        let d = try definition("""
        { name: "Quick", duration: 0.05, samples: 5,
          poses: { a: { torso: 0 }, b: { torso: 6 } },
          timeline: [{ at: 0, pose: "a" }, { at: 0.025, pose: "b" }] }
        """)
        let poses = try Generator.resolvePoses(d)
        let keys = try #require(d.timeline)
        let times = (0..<5).map { Float($0) / 5 * 0.05 }
        let heads = SecondaryMotion.springHead(at: times, keys: keys, poses: poses, duration: 0.05)
        let seam = abs(heads[0] - heads[4])
        let largest = (0..<4).map { abs(heads[$0 + 1] - heads[$0]) }.max()!
        #expect(seam <= largest * 1.5 + 1e-4, "seam \(seam) vs largest step \(largest)")
        // A 2.5 Hz spring can't follow a 20 Hz swing between 0° and 6°: once settled it sits near the middle
        // (3.04° at the first sample; a two-rep warm-up would still be at 1.95°). The torso is at 0° there.
        #expect(abs(heads[0] - 3 * .pi / 180) < 0.25 * .pi / 180, "head starts at \(heads[0] * 180 / .pi)°")
    }

    /// A thousand frames in half a second: warm-up and recording share one grid, so the head still closes the loop.
    @Test func headSpringLoopsSmoothlyWithManySamples() throws {
        let d = try definition("""
        { name: "Dense", duration: 0.5, samples: 1000,
          poses: { a: { head: 0 }, b: { head: 20 } },
          timeline: [{ at: 0, pose: "a" }, { at: 0.25, pose: "b" }] }
        """)
        let poses = try Generator.resolvePoses(d)
        let keys = try #require(d.timeline)
        let times = (0..<1000).map { Float($0) / 1000 * 0.5 }
        let heads = SecondaryMotion.springHead(at: times, keys: keys, poses: poses, duration: 0.5)
        let seam = abs(heads[0] - heads[999])
        let largest = (0..<999).map { abs(heads[$0 + 1] - heads[$0]) }.max()!
        #expect(seam <= largest * 1.5 + 1e-4, "seam \(seam) vs largest step \(largest)")
    }

    /// A rep shorter than one 1/240 s step is still sampled at every key, so the spring settles mid-swing.
    @Test func headSpringSeesEveryKeyInAVeryShortRep() throws {
        let d = try definition("""
        { name: "Blink", duration: 0.004, samples: 4,
          poses: { a: { torso: 0 }, b: { torso: 6 } },
          timeline: [{ at: 0, pose: "a" }, { at: 0.002, pose: "b" }] }
        """)
        let poses = try Generator.resolvePoses(d)
        let keys = try #require(d.timeline)
        let times = (0..<4).map { Float($0) / 4 * 0.004 }
        let heads = SecondaryMotion.springHead(at: times, keys: keys, poses: poses, duration: 0.004)
        #expect(abs(heads[0] - 3 * .pi / 180) < 0.25 * .pi / 180, "head starts at \(heads[0] * 180 / .pi)°")
    }

    @Test func keysCloserThanAMillisecondAreErrors() throws {
        let crowded = try definition("""
        { name: "X", duration: 1, poses: { a: {}, b: { torso: 10 } }, timeline: [{ at: 0, pose: "a" }, { at: 0.0005, pose: "b" }] }
        """)
        #expect(throws: GeneratorError.self) { try Generator.generate(crowded, id: "x") }
        let wrapped = try definition("""
        { name: "X", duration: 1, poses: { a: {}, b: { torso: 10 } }, timeline: [{ at: 0, pose: "a" }, { at: 0.9995, pose: "b" }] }
        """)
        #expect(throws: GeneratorError.self) { try Generator.generate(wrapped, id: "x") }
    }

    @Test func nonFiniteKeyTimesAreErrors() throws {
        let d = try definition("""
        { name: "X", duration: 1, poses: { a: {}, b: { torso: 10 } },
          timeline: [{ at: 0, pose: "a" }, { at: NaN, pose: "b" }, { at: 0.5, pose: "a" }] }
        """)
        #expect(throws: GeneratorError.self) { try Generator.generate(d, id: "x") }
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

@Suite("Secondary motion")
struct SecondaryMotionTests {
    @Test func defaultEaseStartsAndStopsWithoutAJolt() {
        #expect(Ease.inOut.apply(0) == 0)
        #expect(Ease.inOut.apply(1) == 1)
        #expect(abs(Ease.inOut.apply(0.5) - 0.5) < 1e-6)
        // Smoothstep would already be at 0.0012 here; the quintic has barely moved.
        #expect(Ease.inOut.apply(0.02) < 0.0001)
        #expect(Ease.inOut.apply(0.98) > 0.9999)
    }

    @Test func movingExercisesAreSampledThirtyTimesASecond() throws {
        #expect(try exercise("back-squat").animation.frames.count == 90)   // 3.0 s
        #expect(try exercise("pull-up").animation.frames.count == 84)      // 2.8 s
    }

    /// Overlapping action: the hanging legs rise a beat after the hips instead of in lockstep.
    @Test func legsTrailTheHipsInAPullUp() throws {
        let pullUp = try exercise("pull-up").animation
        func halfwayUp(_ joint: Joint) -> Double {
            let n = 1200
            let times = (0..<n).map { Double($0) / Double(n) * Double(pullUp.duration) }
            let heights = times.map { pullUp.points(at: $0)[joint.rawValue].y }
            let middle = (heights.min()! + heights.max()!) / 2
            return times[heights.firstIndex { $0 > middle }!]
        }
        let lag = halfwayUp(.ankleL) - halfwayUp(.pelvis)
        #expect(lag > 0.03, "ankles reach halfway \(lag) s after the pelvis")
    }

    /// Follow-through: the head trails the torso through the move, but never by more than the cap.
    @Test func headFollowsThroughWithoutFlopping() throws {
        let definition = try exercise("back-squat").definition
        let poses = try Generator.resolvePoses(definition)
        let keys = try #require(definition.timeline)
        let duration = try #require(definition.duration)
        let times = (0..<90).map { Float($0) / 90 * duration }
        let heads = SecondaryMotion.springHead(at: times, keys: keys, poses: poses, duration: duration)
        let authored = times.map { SecondaryMotion.layered($0, keys: keys, poses: poses, duration: duration).head }
        let gaps = zip(heads, authored).map { abs($0 - $1) }
        #expect(gaps.max()! > 0.5 * .pi / 180)
        #expect(gaps.max()! <= SecondaryMotion.headMaxLag + 1e-4)
    }
}
