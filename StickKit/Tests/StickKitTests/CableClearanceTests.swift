import Foundation
import simd
@testable import StickAuthoring
import StickKit
import Testing

/// Cables run from the pulley to the hand without cutting through the body. Body parts are rough
/// capsules around the joints; the last 14 cm of cable (the handle in the fist) is skipped.
@Suite("Cables")
struct CableClearanceTests {
    static let animations: [(String, StickAnimation)] = Generator.generateAll(in: RepoPaths.definitions(from: #filePath))
        .compactMap { id, result in (try? result.get()).map { (id, $0.animation) } }
        .filter { _, a in a.props.contains { if case let .link(_, _, _, width, _, _) = $0 { width < 0.025 } else { false } } }

    static let capsules: [(String, Joint, Joint, Float)] = [
        ("torso", .pelvis, .neck, 0.11), ("head", .neck, .head, 0.09),
        ("left shoulder", .neck, .shoulderL, 0.06), ("right shoulder", .neck, .shoulderR, 0.06),
        ("left upper arm", .shoulderL, .elbowL, 0.045), ("right upper arm", .shoulderR, .elbowR, 0.045),
        ("left forearm", .elbowL, .wristL, 0.035), ("right forearm", .elbowR, .wristR, 0.035),
        ("left thigh", .hipL, .kneeL, 0.07), ("right thigh", .hipR, .kneeR, 0.07),
        ("left shin", .kneeL, .ankleL, 0.045), ("right shin", .kneeR, .ankleR, 0.045),
    ]

    @Test(arguments: animations.map(\.0))
    func cablesClearTheBody(id: String) throws {
        let animation = try #require(Self.animations.first { $0.0 == id }?.1)
        func distance(_ p: SIMD3<Float>, _ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
            let d = b - a
            let t = simd_clamp(simd_dot(p - a, d) / max(simd_length_squared(d), 1e-8), 0, 1)
            return simd_distance(p, a + d * t)
        }
        var worst: (depth: Float, part: String, time: Double) = (0, "", 0)
        for i in 0..<60 {
            let time = Double(i) / 60 * Double(animation.duration)
            let p = animation.points(at: time)
            for case let .link(from, to, _, width, _, _) in animation.props where width < 0.025 {
                let start = from.resolve(p), end = to.resolve(p)
                guard simd_distance(start, end) > 0.2 else { continue }
                for k in 0...80 {
                    let q = start + (end - start) * Float(k) / 80
                    if simd_distance(q, end) < 0.14 || simd_distance(q, start) < 0.05 { continue }
                    for (part, a, b, radius) in Self.capsules {
                        let depth = radius - distance(q, p[a.rawValue], p[b.rawValue])
                        if depth > worst.depth { worst = (depth, part, time) }
                    }
                }
            }
        }
        #expect(worst.depth < 0.01, "cable \(Int(worst.depth * 1000)) mm into the \(worst.part) at \(worst.time) s")
    }
}
