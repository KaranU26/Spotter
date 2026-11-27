// stick-body: builds StickKit/Sources/StickKit/Resources/athlete.body from MakeHuman's CC0 assets in
// Exercises/Model/makehuman/ (see the README there).
//
// 1. Shape: the neutral base mesh, plus the male targets (all three ethnic blends equally) and the
//    max-muscle target at `muscle` strength.
// 2. Skeleton: MakeHuman joint positions on the shaped mesh give the rest positions of our 18 joints.
//    Each of MakeHuman's 163 bones maps to one of our 17 body segments; skin weights follow.
// 3. Look: the body, its eyes, the tights helper cut into shorts, and the hair helper as short hair.
// 4. Muscles: each vertex is labelled with the muscle under it, by where it sits on its segment,
//    so exercises can highlight what they work. Creases get a cavity value for shading.

import Foundation
import simd
import StickKit

let muscleAmount: Float = 1.5    // 0 = average muscle, 1 = MakeHuman's maximum; above 1 goes past it
/// Muscle target strength on the face (decimetre units in MakeHuman: the fade runs from the jaw to the cheekbones).
let faceMuscle: Float = 0.35
let pumpScale: Float = 1.5
/// Extra size per muscle, in metres (times pumpScale), pushed out along the surface: a bodybuilder's V-taper and arms.
let pump: [MuscleTag: Float] = [
    .shoulders: 0.016, .chest: 0.013, .lats: 0.014, .traps: 0.014, .upperBack: 0.009,
    .biceps: 0.012, .triceps: 0.012, .forearms: 0.007,
    .quads: 0.014, .hamstrings: 0.009, .adductors: 0.006, .calves: 0.010, .glutes: 0.007,
    .abs: 0.004, .obliques: 0.003, .lowerBack: 0.005, .abductors: 0.004,
]
let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../../Exercises/Model/makehuman").standardizedFileURL
let output = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../StickKit/Resources/athlete.body").standardizedFileURL

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("stick-body: \(message)\n".utf8))
    exit(1)
}

func read(_ name: String) -> String {
    guard let text = try? String(contentsOf: source.appendingPathComponent(name), encoding: .utf8) else {
        fail("missing \(name) in \(source.path)")
    }
    return text
}

@MainActor func run() {
    // MARK: Mesh

    var positions: [SIMD3<Float>] = []
    var groupFaces: [String: [[Int]]] = [:]
    do {
        var group = ""
        for line in read("base.obj").split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("v ") {
                let p = line.split(separator: " ").dropFirst().compactMap { Float($0) }
                positions.append([p[0], p[1], p[2]])
            } else if line.hasPrefix("g ") {
                group = String(line.dropFirst(2))
            } else if line.hasPrefix("f ") {
                let ids = line.split(separator: " ").dropFirst().compactMap { Int($0.split(separator: "/")[0]) }.map { $0 - 1 }
                groupFaces[group, default: []].append(ids)
            }
        }
    }
    let bodyFaces = groupFaces["body"] ?? []
    let bodyVertexIDs = Array(Set(bodyFaces.flatMap { $0 })).sorted()
    print("base mesh: \(positions.count) vertices, \(bodyFaces.count) body faces")

    func applyTarget(_ name: String, weight: Float) {
        for line in read(name).split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: " ")
            guard parts.count == 4, let i = Int(parts[0]), let x = Float(parts[1]), let y = Float(parts[2]), let z = Float(parts[3]) else { continue }
            positions[i] += SIMD3(x, y, z) * weight
        }
    }
    for race in ["caucasian", "african", "asian"] { applyTarget("\(race)-male-young.target", weight: 1.0 / 3) }
    // MARK: Skeleton

    struct Skel: Decodable {
        struct Bone: Decodable { let head: String; let tail: String; let parent: String? }
        let bones: [String: Bone]
        let joints: [String: [Int]]
    }
    guard let skel = try? JSONDecoder().decode(Skel.self, from: Data(read("default.mhskel").utf8)) else { fail("can't read default.mhskel") }
    func joint(_ name: String) -> SIMD3<Float> {
        guard let ids = skel.joints[name], !ids.isEmpty else { fail("no joint \(name)") }
        return ids.reduce(SIMD3<Float>.zero) { $0 + positions[$1] } / Float(ids.count)
    }
    func head(_ bone: String) -> SIMD3<Float> {
        guard let b = skel.bones[bone] else { fail("no bone \(bone)") }
        return joint(b.head)
    }

    // The muscle target past its maximum thickens the jaw and puffs the cheeks, which reads as brutish, so
    // it fades to `faceMuscle` from the base of the skull up: a bodybuilder's neck under a normal face.
    do {
        let skull = joint(skel.bones["head"]!.head).y
        var weights = [Int: Float]()
        for line in read("universal-male-young-maxmuscle-averageweight.target").split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: " ")
            guard parts.count == 4, let i = Int(parts[0]), let x = Float(parts[1]), let y = Float(parts[2]), let z = Float(parts[3]) else { continue }
            let w = weights[i] ?? simd_mix(muscleAmount, faceMuscle, simd_smoothstep(skull - 0.5, skull + 0.3, positions[i].y))
            weights[i] = w
            positions[i] += SIMD3(x, y, z) * w
        }
        // A slightly narrower face (5 %), eased in above the jaw so the neck keeps its width.
        let centreX = joint(skel.bones["head"]!.head).x
        for i in positions.indices {
            let k = 1 - 0.05 * simd_smoothstep(skull - 0.3, skull + 0.3, positions[i].y)
            positions[i].x = centreX + (positions[i].x - centreX) * k
        }
    }

    // Units: MakeHuman works in decimetres. Scale so the legs match our skeleton (thigh 0.43 + shin 0.42).
    let legLength = (simd_distance(head("upperleg01.L"), head("lowerleg01.L")) + simd_distance(head("lowerleg01.L"), head("foot.L"))
        + simd_distance(head("upperleg01.R"), head("lowerleg01.R")) + simd_distance(head("lowerleg01.R"), head("foot.R"))) / 2
    let scale = 0.85 / legLength
    let floorY = bodyVertexIDs.map { positions[$0].y }.min() ?? 0
    positions = positions.map { SIMD3($0.x, $0.y - floorY, $0.z) * scale }

    // Recompute joint helpers in metres.
    func jointM(_ name: String) -> SIMD3<Float> {
        guard let ids = skel.joints[name] else { fail("no joint \(name)") }
        return ids.reduce(SIMD3<Float>.zero) { $0 + positions[$1] } / Float(ids.count)
    }
    func headOf(_ bone: String) -> SIMD3<Float> { jointM(skel.bones[bone]!.head) }
    func tailOf(_ bone: String) -> SIMD3<Float> { jointM(skel.bones[bone]!.tail) }

    let noseZ = bodyFaces.flatMap { $0 }.map { positions[$0] }.filter { $0.y > headOf("head").y }.map(\.z).max() ?? 0
    print(String(format: "scale %.4f, facing %@, left side at x %@", scale, noseZ > headOf("head").z ? "+Z" : "-Z",
                 headOf("upperarm01.L").x > 0 ? "+" : "-"))

    // Rest pose of our 18 joints on this body.
    var rest = [SIMD3<Float>](repeating: .zero, count: Joint.allCases.count)
    for (side, sfx) in [("L", ".L"), ("R", ".R")] {
        let isL = side == "L"
        rest[(isL ? Joint.shoulderL : .shoulderR).rawValue] = headOf("upperarm01\(sfx)")
        rest[(isL ? Joint.elbowL : .elbowR).rawValue] = headOf("lowerarm01\(sfx)")
        rest[(isL ? Joint.wristL : .wristR).rawValue] = headOf("wrist\(sfx)")
        rest[(isL ? Joint.hipL : .hipR).rawValue] = headOf("upperleg01\(sfx)")
        rest[(isL ? Joint.kneeL : .kneeR).rawValue] = headOf("lowerleg01\(sfx)")
        rest[(isL ? Joint.ankleL : .ankleR).rawValue] = headOf("foot\(sfx)")
        rest[(isL ? Joint.toeL : .toeR).rawValue] = tailOf("foot\(sfx)")
    }
    let hipMid = (rest[Joint.hipL.rawValue] + rest[Joint.hipR.rawValue]) / 2
    let shoulderMid = (rest[Joint.shoulderL.rawValue] + rest[Joint.shoulderR.rawValue]) / 2
    // Poses keep the back about 0.15 m behind the spine line (benches, pads), so put the spine line there.
    let chestY = shoulderMid.y - 0.10
    let backAtChest = bodyVertexIDs.map { positions[$0] }.filter { abs($0.y - chestY) < 0.03 && abs($0.x) < 0.05 }.map(\.z).min() ?? shoulderMid.z
    rest[Joint.pelvis.rawValue] = SIMD3(0, hipMid.y + 0.06, hipMid.z)
    rest[Joint.chest.rawValue] = SIMD3(0, chestY, backAtChest + 0.15)
    rest[Joint.neck.rawValue] = headOf("neck01")
    rest[Joint.head.rawValue] = (headOf("head") + tailOf("head")) / 2
    rest[Joint.spine.rawValue] = rest[Joint.pelvis.rawValue] + (rest[Joint.chest.rawValue] - rest[Joint.pelvis.rawValue]) * Joint.spineFraction
    let restPose = Pose(points: rest)
    let frames = BodyRig.frames(restPose)
    print(String(format: "torso %.3f m, chest joint %.3f m in front of the back", simd_distance(rest[Joint.pelvis.rawValue], rest[Joint.chest.rawValue]),
                 rest[Joint.chest.rawValue].z - backAtChest))

    // MARK: Skin weights

    func segment(for bone: String) -> [(BodySegment, Float)]? {
        let side = bone.hasSuffix(".L") ? "L" : bone.hasSuffix(".R") ? "R" : ""
        func s(_ l: BodySegment, _ r: BodySegment) -> BodySegment { side == "L" ? l : r }
        let name = bone.replacingOccurrences(of: ".L", with: "").replacingOccurrences(of: ".R", with: "")
        switch name {
        case "root", "pelvis", "spine05": return [(.hips, 1)]
        case "spine04": return [(.hips, 0.5), (.chest, 0.5)]
        case "spine03", "spine02", "spine01", "breast": return [(.chest, 1)]
        case "neck01": return [(.chest, 0.4), (.head, 0.6)]
        case "neck02", "neck03", "head": return [(.head, 1)]
        case "clavicle": return [(s(.shoulderL, .shoulderR), 1)]
        case "shoulder01": return [(s(.shoulderL, .shoulderR), 0.5), (s(.upperArmL, .upperArmR), 0.5)]
        case "upperarm01", "upperarm02": return [(s(.upperArmL, .upperArmR), 1)]
        case "lowerarm01", "lowerarm02": return [(s(.forearmL, .forearmR), 1)]
        case "wrist": return [(s(.handL, .handR), 1)]
        case "upperleg01", "upperleg02": return [(s(.thighL, .thighR), 1)]
        case "lowerleg01", "lowerleg02": return [(s(.shinL, .shinR), 1)]
        case "foot": return [(s(.footL, .footR), 1)]
        default:
            if name.hasPrefix("finger") || name.hasPrefix("metacarpal") { return [(s(.handL, .handR), 1)] }
            if name.hasPrefix("toe") { return [(s(.footL, .footR), 1)] }
            return nil
        }
    }
    func resolve(_ bone: String) -> [(BodySegment, Float)] {
        var b: String? = bone
        while let name = b {
            if let m = segment(for: name) { return m }
            b = skel.bones[name]?.parent
        }
        return [(.head, 1)]
    }

    struct WeightsFile: Decodable { let weights: [String: [[Double]]] }
    guard let weightsFile = try? JSONDecoder().decode(WeightsFile.self, from: Data(read("default_weights.mhw").utf8)) else { fail("can't read weights") }
    var segmentWeights = [[Float]](repeating: [Float](repeating: 0, count: BodySegment.allCases.count), count: positions.count)
    for (bone, list) in weightsFile.weights {
        let targets = resolve(bone)
        for pair in list where pair.count == 2 {
            let v = Int(pair[0]), w = Float(pair[1])
            guard v < positions.count else { continue }
            for (seg, share) in targets { segmentWeights[v][seg.rawValue] += w * share }
        }
    }

    // The back bends at the spine joint, so the lower and upper back share the torso by height: all hips
    // below the waist, all chest over the lower ribs, blended in between so a curl folds smoothly.
    do {
        let hipsRest = frames[BodySegment.hips.rawValue]
        let up = simd_normalize(rest[Joint.chest.rawValue] - rest[Joint.pelvis.rawValue])
        let bend = simd_distance(rest[Joint.pelvis.rawValue], rest[Joint.spine.rawValue])
        let h = BodySegment.hips.rawValue, c = BodySegment.chest.rawValue
        for v in segmentWeights.indices {
            let total = segmentWeights[v][h] + segmentWeights[v][c]
            guard total > 0 else { continue }
            let y = simd_dot(positions[v] - hipsRest.origin, up)
            let share = simd_smoothstep(bend - 0.07, bend + 0.10, y)
            segmentWeights[v][h] = total * (1 - share)
            segmentWeights[v][c] = total * share
        }
    }

    var fist = [SIMD3<Float>](repeating: .zero, count: 2), knuckles = [SIMD3<Float>](repeating: .zero, count: 2)
    var openPalm = [SIMD3<Float>](repeating: .zero, count: 2), openFingers = [SIMD3<Float>](repeating: .zero, count: 2)
    // MakeHuman's hands are open at rest; keep that shape for flat-hand poses before curling the fists.
    var openPositions = [Int: SIMD3<Float>]()
    var curledPositions = [Int: SIMD3<Float>]()

    // MARK: Grip
    // Curl the fingers (MakeHuman's rest hands are open) so the hands read as holding the bar.
    do {
        var fingerWeights = [Int: [(String, Float)]]()
        for (bone, list) in weightsFile.weights where bone.hasPrefix("finger") {
            for pair in list where pair.count == 2 { fingerWeights[Int(pair[0]), default: []].append((bone, Float(pair[1]))) }
        }
        let curl: [String: Float] = ["1-1": 40, "1-2": 45, "1-3": 40,
                                     "2-1": 50, "2-2": 70, "2-3": 45, "3-1": 55, "3-2": 72, "3-3": 45,
                                     "4-1": 58, "4-2": 72, "4-3": 45, "5-1": 62, "5-2": 70, "5-3": 45]
        var globals = [String: simd_float4x4]()
        for (k, sfx) in [".L", ".R"].enumerated() {
            let side: Float = sfx == ".L" ? 1 : -1
            let along = simd_normalize(headOf("finger3-2\(sfx)") - headOf("finger3-1\(sfx)"))
            // MakeHuman's rest palms face the thighs, so fingers curl towards the body's midline.
            var palm = SIMD3<Float>(-side, 0, 0) - along * simd_dot(SIMD3<Float>(-side, 0, 0), along)
            palm = simd_normalize(palm)
            // The open hand's directions: wrist to the middle fingertip, and the palm across it.
            let reach = simd_normalize(tailOf("finger3-3\(sfx)") - headOf("wrist\(sfx)"))
            openFingers[k] = reach
            openPalm[k] = simd_normalize(palm - reach * simd_dot(palm, reach))
            for f in 1...5 {
                for k in 1...3 {
                    let name = "finger\(f)-\(k)\(sfx)"
                    guard let bone = skel.bones[name] else { continue }
                    let h = jointM(bone.head), t = jointM(bone.tail)
                    let dir = simd_normalize(t - h)
                    // Fingers fold into the palm; the thumb folds across it towards the little finger.
                    let toPinky = simd_normalize(headOf("finger5-1\(sfx)") - headOf("finger2-1\(sfx)"))
                    let thumbBend = toPinky   // the thumb wraps over the fingers
                    let bendTo = f == 1 ? simd_normalize(thumbBend) : palm
                    let axis = simd_normalize(simd_cross(dir, bendTo))
                    let angle = (curl["\(f)-\(k)"] ?? 0) * .pi / 180
                    let r = simd_float4x4(simd_quatf(angle: angle, axis: axis))
                    var toOrigin = matrix_identity_float4x4; toOrigin.columns.3 = SIMD4(-h, 1)
                    var back = matrix_identity_float4x4; back.columns.3 = SIMD4(h, 1)
                    let parent = globals[bone.parent ?? ""] ?? matrix_identity_float4x4
                    globals[name] = parent * back * r * toOrigin
                }
            }
        }
        defer {
            // Each fist's grip: the middle of the loop formed by the palm and the curled fingers.
            for (k, sfx) in [".L", ".R"].enumerated() {
                func centroid(_ bones: [String]) -> SIMD3<Float> {
                    var sum = SIMD3<Float>.zero, total: Float = 0
                    for (bone, list) in weightsFile.weights where bones.contains(bone) {
                        for pair in list where pair.count == 2 && pair[1] > 0.5 {
                            sum += positions[Int(pair[0])]; total += 1
                        }
                    }
                    return total > 0 ? sum / total : headOf("wrist\(sfx)")
                }
                let palm = centroid((1...4).map { "metacarpal\($0)\(sfx)" })
                let ring = (2...5).map { f in (1...3).map { centroid(["finger\(f)-\($0)\(sfx)"]) } }
                let loop = [palm] + (0..<3).map { k in ring.reduce(SIMD3<Float>.zero) { $0 + $1[k] } / 4 }
                fist[k] = loop.reduce(SIMD3<Float>.zero, +) / Float(loop.count)
                knuckles[k] = simd_normalize(headOf("finger5-1\(sfx)") - headOf("finger2-1\(sfx)"))
            }
        }
        for (v, list) in fingerWeights where v < positions.count {
            openPositions[v] = positions[v]
            let p = SIMD4(positions[v], 1)
            var moved = SIMD3<Float>.zero, total: Float = 0
            for (bone, w) in list {
                guard let g = globals[bone] else { continue }
                let q = g * p
                moved += SIMD3(q.x, q.y, q.z) * w
                total += w
            }
            positions[v] = moved + positions[v] * max(0, 1 - total)
            curledPositions[v] = positions[v]
        }
    }

    // MARK: Pieces to keep

    func cut(_ faces: [[Int]], keep: (SIMD3<Float>) -> Bool) -> [[Int]] {
        faces.filter { face in face.allSatisfy { keep(positions[$0]) } }
    }
    let hipY = hipMid.y
    let kneeY = (rest[Joint.kneeL.rawValue].y + rest[Joint.kneeR.rawValue].y) / 2
    let headCenter = rest[Joint.head.rawValue]
    var pieces: [(BodyModel.Material, [[Int]])] = [
        (.skin, bodyFaces),
        (.eyes, (groupFaces["helper-l-eye"] ?? []) + (groupFaces["helper-r-eye"] ?? [])),
    ]
    pieces = pieces.filter { !$0.1.isEmpty }
    for (m, f) in pieces { print("\(m): \(f.count) faces") }

    // Helpers (eyes, tights, hair) take the weights of the nearest body vertex.
    for (material, faces) in pieces where material != .skin {
        for v in Set(faces.flatMap { $0 }) {
            let p = positions[v]
            var best = bodyVertexIDs[0], bestD = Float.infinity
            for b in bodyVertexIDs {
                let d = simd_distance_squared(p, positions[b])
                if d < bestD { bestD = d; best = b }
            }
            segmentWeights[v] = segmentWeights[best]
        }
    }

    // MARK: Normals, neighbours, cavity

    var normals = [SIMD3<Float>](repeating: .zero, count: positions.count)
    var neighbours = [Set<Int>](repeating: [], count: positions.count)
    for (_, faces) in pieces {
        for f in faces {
            for i in 1..<(f.count - 1) {
                let n = simd_cross(positions[f[i]] - positions[f[0]], positions[f[i + 1]] - positions[f[0]])
                for v in [f[0], f[i], f[i + 1]] { normals[v] += n }
            }
            for i in f.indices {
                neighbours[f[i]].insert(f[(i + 1) % f.count])
                neighbours[f[(i + 1) % f.count]].insert(f[i])
            }
        }
    }
    var cavity = [Float](repeating: 0, count: positions.count)
    func shade() {
        normals = [SIMD3<Float>](repeating: .zero, count: positions.count)
        for (_, faces) in pieces {
            for f in faces {
                for i in 1..<(f.count - 1) {
                    let n = simd_cross(positions[f[i]] - positions[f[0]], positions[f[i + 1]] - positions[f[0]])
                    for v in [f[0], f[i], f[i + 1]] { normals[v] += n }
                }
            }
        }
        normals = normals.map { simd_length($0) > 1e-9 ? simd_normalize($0) : [0, 1, 0] }
        for v in positions.indices where !neighbours[v].isEmpty {
            var sum: Float = 0
            for n in neighbours[v] { sum += simd_dot(normals[v], simd_normalize(positions[n] - positions[v] + 1e-9)) }
            cavity[v] = sum / Float(neighbours[v].count)
        }
        for _ in 0..<2 {  // smooth out mesh noise
            cavity = cavity.indices.map { v in
                neighbours[v].isEmpty ? cavity[v] : (cavity[v] + neighbours[v].reduce(0) { $0 + cavity[$1] }) / Float(neighbours[v].count + 1)
            }
        }
    }
    shade()
    // MARK: Muscles

    let torsoHeight = simd_distance(rest[Joint.pelvis.rawValue], rest[Joint.chest.rawValue])
    // Middle of the body's depth at each height, so "front" and "back" don't depend on how the spine line leans.
    var sliceMin = [Int: Float](), sliceMax = [Int: Float]()
    let hipsFrame = frames[BodySegment.hips.rawValue]
    for v in bodyVertexIDs {
        let l = hipsFrame.local(positions[v])
        guard abs(l.x) < 0.07 else { continue }
        let bin = Int((l.y / torsoHeight * 20).rounded(.down))
        sliceMin[bin] = min(sliceMin[bin] ?? .infinity, l.z)
        sliceMax[bin] = max(sliceMax[bin] ?? -.infinity, l.z)
    }
    func depthCenter(_ t: Float) -> Float {
        let bin = Int((t * 20).rounded(.down))
        guard let lo = sliceMin[bin], let hi = sliceMax[bin] else { return 0 }
        return (lo + hi) / 2
    }
    func tag(_ v: Int) -> MuscleTag {
        let w = segmentWeights[v]
        guard let segIndex = w.indices.max(by: { w[$0] < w[$1] }), w[segIndex] > 0 else { return .none }
        let seg = BodySegment(rawValue: segIndex)!
        let p = positions[v]
        let frame = frames[segIndex]
        let local = frame.local(p)
        let u = local.y / frame.length

        switch seg {
        case .hips, .chest, .shoulderL, .shoulderR, .head:
            let torso = frames[BodySegment.hips.rawValue].local(p)
            let t = torso.y / torsoHeight
            let x = abs(torso.x), z = torso.z - depthCenter(t)
            if seg == .head { return (local.z < -0.01 && t < 1.7) ? .traps : .none }
            if seg == .shoulderL || seg == .shoulderR {
                if u > 0.62 { return .shoulders }
                return z < 0 ? .traps : (t < 1.32 ? .chest : .traps)
            }
            if z > 0.01 {
                if t > 0.74 && t < 1.38 && x < 0.17 { return .chest }
                if t > -0.08 && t <= 0.74 { return x < 0.075 ? .abs : (x < 0.16 ? .obliques : .lats) }
                if t <= -0.08 && x > 0.11 { return .abductors }
                return .none
            } else {
                if t > 1.12 { return .traps }
                if t < -0.02 { return x > 0.13 ? .abductors : .glutes }
                if t > 0.72 && x < 0.095 { return .upperBack }
                if x >= 0.075 && t > 0.28 { return .lats }
                if t <= 0.55 && x < 0.075 { return .lowerBack }
                return x < 0.1 ? .upperBack : .lats
            }
        case .upperArmL, .upperArmR:
            if u < 0.3 { return .shoulders }
            return local.z > 0 ? .biceps : .triceps
        case .forearmL, .forearmR:
            return u < 0.78 ? .forearms : .none
        case .thighL, .thighR:
            let inward = simd_dot(frame.rotation.transpose * (rest[Joint.pelvis.rawValue] - frame.origin), [1, 0, 0]) > 0 ? local.x : -local.x
            if u < 0.14 && local.z < 0 { return .glutes }
            if inward > 0.035 && u < 0.6 && abs(local.z) < 0.05 { return .adductors }
            if u > 0.93 { return .none }
            return local.z > -0.015 ? .quads : .hamstrings
        case .shinL, .shinR:
            return (local.z < 0 && u < 0.72) ? .calves : .none
        default:
            return .none
        }
    }
    var tags = positions.indices.map { v in segmentWeights[v].reduce(0, +) > 0 ? tag(v) : .none }
    // Soft edges: a vertex's weight is how much of its neighbourhood shares its muscle.
    var tagWeights: [Float] = tags.map { $0 == .none ? 0 : 1 }
    for _ in 0..<7 {
        tagWeights = tagWeights.indices.map { v in
            guard tags[v] != .none, !neighbours[v].isEmpty else { return tagWeights[v] }
            let same = neighbours[v].reduce(Float(0)) { $0 + (tags[$1] == tags[v] ? tagWeights[$1] : 0) }
            return (tagWeights[v] + same) / Float(neighbours[v].count + 1)
        }
    }

    // Pump: grow each muscle outward, softened at its edges, then re-shade.
    do {
        let eyes = Set(pieces.filter { $0.0 == .eyes }.flatMap { $0.1.flatMap { $0 } })
        var grow = [Float](repeating: 0, count: positions.count)
        for v in bodyVertexIDs { grow[v] = (pump[tags[v]] ?? 0) * tagWeights[v] * pumpScale }
        for _ in 0..<3 {   // blend neighbouring muscles' amounts so seams don't step
            grow = grow.indices.map { v in
                neighbours[v].isEmpty ? grow[v] : (grow[v] * 2 + neighbours[v].reduce(0) { $0 + grow[$1] }) / Float(neighbours[v].count + 2)
            }
        }
        for v in positions.indices where !eyes.contains(v) { positions[v] += normals[v] * grow[v] }
        shade()
    }

    // Shorts, painted on: a signed distance in metres to the waistband and the hem, positive inside.
    // The hem runs square across each thigh, measured along the thigh, not by height.
    var shortsField = [Float](repeating: -1, count: positions.count)
    do {
        let hipsFrame = frames[BodySegment.hips.rawValue]
        let waistband: Float = 0.07          // above the pelvis joint
        let hem: Float = 0.36                // of the thigh's length
        for v in bodyVertexIDs {
            let w = segmentWeights[v]
            guard let s = w.indices.max(by: { w[$0] < w[$1] }),
                  [BodySegment.hips, .thighL, .thighR, .chest].map(\.rawValue).contains(s) else { continue }
            let p = positions[v]
            let toWaist = waistband - hipsFrame.local(p).y
            let thigh = frames[(p.x >= 0 ? BodySegment.thighL : .thighR).rawValue]
            let toHem = hem * thigh.length - thigh.local(p).y
            shortsField[v] = min(toWaist, toHem)
        }
        // A little loft at the hem and waistband, like fabric sitting on skin.
        for v in bodyVertexIDs where shortsField[v] > -0.01 {
            positions[v] += normals[v] * 0.004 * simd_smoothstep(-0.01, 0.012, shortsField[v])
        }
        shade()
    }

    // A short buzz cut, as a signed distance (metres, + is hair) to a hairline that wraps the head: about
    // 2.5 cm above the top of the forehead's curve at the front (a normal hairline, a third of the face up from
    // the brows), down to just above the ears at the sides, and to the nape at the back. Heights are along the
    // head segment, measured from its end; the azimuth is around the head's vertical axis, 0 = straight ahead.
    // Stored per vertex and cut per pixel, so the hairline is smooth however the mesh is triangulated.
    func hairField(_ v: Int) -> Float {
        let frame = frames[BodySegment.head.rawValue]
        let l = frame.local(positions[v])
        let height = l.y - frame.length
        let azimuth = atan2(abs(l.x), l.z - 0.01) * 180 / .pi   // 0 front, 90 side, 180 back
        var line: Float = 0.025                                                    // forehead
        line += 0.008 * simd_smoothstep(15, 38, azimuth) * (1 - simd_smoothstep(38, 58, azimuth))  // temples recede a little
        line = simd_mix(line, -0.035, simd_smoothstep(50, 72, azimuth))             // sideburns in front of the ears
        line = simd_mix(line, -0.016, simd_smoothstep(74, 88, azimuth))             // over the ears
        line = simd_mix(line, -0.095, simd_smoothstep(100, 150, azimuth))           // down to the nape
        // Nothing below the jaw line (shoulders and chest can be "behind" the head in its frame).
        guard height > -0.13 else { return -0.03 }
        return height - line
    }

    // Brows, a lash line on the upper lids and the shadow between the lips, painted with the hair's field
    // (same signed units: ≥ +9 mm is full colour, below -2.4 mm none) so they're cut per pixel too.
    let eyeCentres: [SIMD3<Float>] = ["helper-l-eye", "helper-r-eye"].map { g in
        let ids = Set((groupFaces[g] ?? []).flatMap { $0 })
        return ids.reduce(SIMD3<Float>.zero) { $0 + positions[$1] } / Float(max(ids.count, 1))
    }
    let eyeRadius: Float = {
        let ids = Set((groupFaces["helper-l-eye"] ?? []).flatMap { $0 })
        return ids.map { simd_distance(positions[$0], eyeCentres[0]) }.max() ?? 0.015
    }()
    let eyeY = (eyeCentres[0].y + eyeCentres[1].y) / 2
    let midline = bodyVertexIDs.filter { abs(positions[$0].x) < 0.004 }
    // Nose tip: the most forward point on the midline a little below the eyes.
    let noseTip = midline.filter { positions[$0].y > eyeY - 0.06 && positions[$0].y < eyeY - 0.02 }
        .max { positions[$0].z < positions[$1].z }.map { positions[$0] } ?? SIMD3(0, eyeY - 0.04, 0.17)
    // The lips meet under the upper lip's underside (normal pointing down), the frontmost part below the nose.
    let (slitY, lipFront): (Float, Float) = {
        let band = midline.filter { positions[$0].y > noseTip.y - 0.06 && positions[$0].y < noseTip.y - 0.015 }
        let front = band.map { positions[$0].z }.max() ?? 0
        let lip = band.filter { positions[$0].z > front - 0.01 }.min { normals[$0].y < normals[$1].y }
        return ((lip.map { positions[$0].y } ?? noseTip.y - 0.03) - 0.0015, front)
    }()
    print(String(format: "face: eyes at y %.3f (radius %.1f mm), nose tip %.1f mm and lips %.1f mm below them", eyeY, eyeRadius * 1000,
                 (eyeY - noseTip.y) * 1000, (eyeY - slitY) * 1000))
    func faceField(_ v: Int) -> Float {
        let p = positions[v], n = normals[v]
        var field: Float = -0.03
        for c in eyeCentres where (p.x > 0) == (c.x > 0) {
            // Brow: a band over each eye, thick at the inner end, arching up and thinning towards the tail.
            let u = (abs(p.x) - (abs(c.x) - 0.016)) / 0.040
            if p.z > c.z - 0.004, u > -0.2, u < 1.2 {
                let t = min(max(u, 0), 1)
                let centre = 0.017 + 0.0075 * sin(.pi * t * 0.8) - 0.002 * t
                let half = simd_mix(Float(0.0058), 0.0026, t)
                var d = half - abs(p.y - c.y - centre)
                d -= 0.006 * (simd_smoothstep(0.85, 1.15, u) + 1 - simd_smoothstep(-0.15, 0.08, u))   // soft ends
                field = max(field, 1.6 * d + 0.002)
            }
            // Lash line: the lid rim right against the eyeball, darker on top.
            let r = simd_distance(p, c)
            if r < eyeRadius + 0.0028, p.z > c.z + 0.004 {
                if p.y > c.y - 0.001 { field = max(field, 0.010) }
            }
        }
        // Between the lips: the rolled-in lip edges, and the mouth behind them.
        let across = abs(p.x)
        // (The lower lip's top edge faces the overhead light and would otherwise read as a bright seam.)
        if across < 0.024, p.y < slitY + 0.003, p.y > slitY - 0.005, p.z > lipFront - 0.02, n.z < 0.85 || n.y > 0.25 {
            field = max(field, 0.0045 * (1 - simd_smoothstep(0.012, 0.024, across)))
        }
        if across < 0.02, p.y < slitY + 0.003, slitY - p.y < 0.008, p.z < lipFront - 0.004, p.z > lipFront - 0.05, n.z < 0 {
            field = max(field, 0.009 * (1 - simd_smoothstep(0.01, 0.02, across)))
        }
        // Nostrils: the inside of the openings faces down and back, and would otherwise read as flat grey wedges.
        if across < 0.024, p.y > noseTip.y - 0.016, p.y < noseTip.y + 0.004, p.z < noseTip.z - 0.004, n.y < -0.25, n.z < 0.35 {
            field = max(field, 0.008)
        }
        return field
    }

    // MARK: Open hands
    // Whatever moved the fists after curling (muscle pump, shading loft) moves the open hands the same way.
    var openFinal = [Int: (position: SIMD3<Float>, normal: SIMD3<Float>)]()
    do {
        var openMesh = positions
        for (v, p) in openPositions { openMesh[v] = p + (positions[v] - (curledPositions[v] ?? p)) }
        var n = [SIMD3<Float>](repeating: .zero, count: positions.count)
        for (_, faces) in pieces {
            for f in faces where f.contains(where: { openPositions[$0] != nil }) {
                for i in 1..<(f.count - 1) {
                    let c = simd_cross(openMesh[f[i]] - openMesh[f[0]], openMesh[f[i + 1]] - openMesh[f[0]])
                    for v in [f[0], f[i], f[i + 1]] { n[v] += c }
                }
            }
        }
        for v in openPositions.keys where simd_distance(openMesh[v], positions[v]) > 1e-5 {
            openFinal[v] = (openMesh[v], simd_length(n[v]) > 1e-9 ? simd_normalize(n[v]) : normals[v])
        }
        // How far the palm's skin sits from the wrist joint, for placing flat hands on a surface.
        for (k, sfx) in [".L", ".R"].enumerated() {
            let wrist = headOf("wrist\(sfx)")
            let side = openPositions.keys.filter { (positions[$0].x > 0) == (k == 0) }
            let depth = side.map { simd_dot(openMesh[$0] - wrist, openPalm[k]) }.max() ?? 0
            print(String(format: "open hand %@: palm skin %.3f m from the wrist joint", sfx, depth))
        }
    }

    // MARK: Write

    var vertices: [BodyModel.Vertex] = []
    var indices: [UInt16] = []
    var open = [UInt16: (position: SIMD3<Float>, normal: SIMD3<Float>)]()
    func top4(_ w: [Float]) -> ((UInt8, UInt8, UInt8, UInt8), (UInt8, UInt8, UInt8, UInt8)) {
        let order = w.indices.sorted { w[$0] > w[$1] }.prefix(4)
        let total = order.reduce(Float(0)) { $0 + w[$1] }
        var s = [UInt8](repeating: 0, count: 4), q = [UInt8](repeating: 0, count: 4)
        for (k, i) in order.enumerated() { s[k] = UInt8(i); q[k] = UInt8((w[i] / max(total, 1e-6) * 255).rounded()) }
        if total <= 0 { q[0] = 255; s[0] = UInt8(BodySegment.hips.rawValue) }
        let fix = 255 - q.reduce(0) { $0 + Int($1) }
        q[0] = UInt8(max(0, min(255, Int(q[0]) + fix)))
        return ((s[0], s[1], s[2], s[3]), (q[0], q[1], q[2], q[3]))
    }
    for (material, faces) in pieces {
        var local = [Int: UInt16]()
        for f in faces {
            var ids: [UInt16] = []
            for v in f {
                if let id = local[v] { ids.append(id); continue }
                let (segs, ws) = top4(segmentWeights[v])
                let hair = material == .skin ? max(hairField(v), faceField(v)) : -0.03
                let muscle = material == .eyes || hair > 0 ? MuscleTag.none : tags[v]
                vertices.append(.init(position: positions[v], normal: normals[v], segments: segs, weights: ws,
                                      tag: muscle.rawValue, tagWeight: UInt8(min(1, max(0, tagWeights[v])) * 255),
                                      cavity: UInt8(min(1, max(0, cavity[v] * 6)) * 255), material: material,
                                      shorts: UInt8(max(1, min(255, 128 + shortsField[v] / 0.03 * 127))),
                                      hand: openFinal[v] == nil ? 0 : (positions[v].x > 0 ? 1 : 2),
                                      hair: UInt8(max(1, min(255, 128 + hair / 0.03 * 127)))))
                let id = UInt16(vertices.count - 1)
                if let o = openFinal[v] { open[id] = o }
                local[v] = id
                ids.append(id)
            }
            for i in 1..<(ids.count - 1) { indices += [ids[0], ids[i], ids[i + 1]] }
        }
    }
    guard vertices.count < 65536 else { fail("too many vertices: \(vertices.count)") }
    let model = BodyModel(restPose: restPose, fistCenter: fist, knuckleAxis: knuckles, openPalm: openPalm, openFingers: openFingers,
                          vertices: vertices, indices: indices, open: open)
    print(String(format: "fist reach %.3f m", model.fistReach))
    try? FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
    do { try model.encoded().write(to: output) } catch { fail("can't write \(output.path): \(error)") }
    let tagCounts = Dictionary(grouping: tags.indices.filter { tags[$0] != .none }, by: { tags[$0] }).mapValues(\.count)
    print("muscles:", tagCounts.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
    print("wrote \(output.path): \(vertices.count) vertices, \(indices.count / 3) triangles, \(model.encoded().count / 1024) KB")

}

run()
