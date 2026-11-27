import simd

/// The pieces of the skinned body that move as one, each driven by our 19-joint pose.
/// A mesh vertex follows up to four of these, blended by its skin weights.
public enum BodySegment: Int, CaseIterable, Sendable {
    case hips, chest, head
    case shoulderL, shoulderR
    case upperArmL, upperArmR, forearmL, forearmR, handL, handR
    case thighL, thighR, shinL, shinR, footL, footR
}

/// Where a segment is: origin, an orthonormal frame (y along the segment, z its front), and its length.
public struct SegmentFrame: Sendable {
    public var origin: SIMD3<Float>
    public var rotation: simd_float3x3
    public var length: Float

    /// Position of `p` in this frame's axes (not normalised by length).
    public func local(_ p: SIMD3<Float>) -> SIMD3<Float> {
        rotation.transpose * (p - origin)
    }
}

public enum BodyRig {
    /// Hands and feet don't stretch, so they keep this nominal length in both poses.
    static let handLength: Float = 0.09

    /// Frame of every segment for a pose. The same rules run on the model's rest pose and on each
    /// animation frame, so a limb's twist stays consistent between them.
    public static func frames(_ pose: Pose) -> [SegmentFrame] {
        // The back bends at the spine joint: the hips piece runs pelvis → spine, the chest piece spine → chest.
        func direction(_ from: Joint, _ to: Joint) -> SIMD3<Float> {
            let d = pose[to] - pose[from]
            return simd_length(d) > 1e-5 ? simd_normalize(d) : [0, 1, 0]
        }
        let lowerUp = direction(.pelvis, .spine), upperUp = direction(.spine, .chest)
        let lowerLength = max(simd_distance(pose[.pelvis], pose[.spine]), 1e-4)
        let upperLength = max(simd_distance(pose[.spine], pose[.chest]), 1e-4)

        func torso(_ sideRaw: SIMD3<Float>, up: SIMD3<Float>) -> simd_float3x3 {
            var side = sideRaw - up * simd_dot(sideRaw, up)
            side = simd_length(side) > 1e-5 ? simd_normalize(side) : [1, 0, 0]
            return simd_float3x3(columns: (side, up, simd_cross(side, up)))
        }
        let hips = torso(pose[.hipL] - pose[.hipR], up: lowerUp)
        // The chest keeps the hips' left-right line, so the shoulders moving (a shrug, one arm reaching)
        // doesn't twist the rib cage.
        let chest = torso(pose[.hipL] - pose[.hipR], up: upperUp)
        let forward = hips.columns.2

        func segment(_ from: SIMD3<Float>, _ to: SIMD3<Float>, front: SIMD3<Float>, fixedLength: Float? = nil) -> SegmentFrame {
            let axis = to - from
            let frame = Anatomy.frame(axis: axis, front: front, fallback: forward)
            return SegmentFrame(origin: from, rotation: frame, length: fixedLength ?? max(simd_length(axis), 1e-4))
        }

        var frames: [SegmentFrame] = []
        frames.append(SegmentFrame(origin: pose[.pelvis], rotation: hips, length: lowerLength))
        frames.append(SegmentFrame(origin: pose[.spine], rotation: chest, length: upperLength))
        frames.append(segment(pose[.neck], pose[.head], front: chest.columns.2))
        for (s, _) in [(Joint.shoulderL, 0), (.shoulderR, 1)] {
            frames.append(segment(pose[.neck], pose[s], front: chest.columns.2))
        }
        var arms: [[SegmentFrame]] = []
        for (s, e, w) in [(Joint.shoulderL, Joint.elbowL, Joint.wristL), (.shoulderR, .elbowR, .wristR)] {
            let upper = pose[e] - pose[s], fore = pose[w] - pose[e]
            let upperFront = Anatomy.front(bend: fore, along: upper, fallback: chest.columns.2)
            let foreFront = Anatomy.front(bend: -upper, along: fore, fallback: chest.columns.2)
            let u = segment(pose[s], pose[e], front: upperFront)
            let f = segment(pose[e], pose[w], front: foreFront)
            let h = SegmentFrame(origin: pose[w], rotation: f.rotation, length: handLength)
            arms.append([u, f, h])
        }
        frames += [arms[0][0], arms[1][0], arms[0][1], arms[1][1], arms[0][2], arms[1][2]]
        var legs: [[SegmentFrame]] = []
        for (h, k, a, t) in [(Joint.hipL, Joint.kneeL, Joint.ankleL, Joint.toeL), (.hipR, .kneeR, .ankleR, .toeR)] {
            let thigh = pose[k] - pose[h], shin = pose[a] - pose[k], foot = pose[t] - pose[a]
            let th = segment(pose[h], pose[k], front: Anatomy.front(bend: -shin, along: thigh, fallback: forward))
            let sh = segment(pose[k], pose[a], front: Anatomy.front(bend: foot, along: shin, fallback: forward))
            let ft = SegmentFrame(origin: pose[a],
                                  rotation: Anatomy.frame(axis: foot, front: Anatomy.front(bend: -shin, along: foot, fallback: lowerUp),
                                                          fallback: lowerUp),
                                  length: handLength)
            legs.append([th, sh, ft])
        }
        frames += [legs[0][0], legs[1][0], legs[0][1], legs[1][1], legs[0][2], legs[1][2]]
        return frames
    }

    /// Matrix taking a rest-pose point on `rest` to where it is on `current`: rotate with the
    /// segment, and stretch along it to the current length.
    public static func transform(from rest: SegmentFrame, to current: SegmentFrame) -> simd_float4x4 {
        let stretch = current.length / max(rest.length, 1e-4)
        let scale = simd_float3x3(diagonal: [1, stretch, 1])
        let linear = current.rotation * scale * rest.rotation.transpose
        let translation = current.origin - linear * rest.origin
        return simd_float4x4(columns: (SIMD4(linear.columns.0, 0), SIMD4(linear.columns.1, 0),
                                       SIMD4(linear.columns.2, 0), SIMD4(translation, 1)))
    }

    public static func transforms(rest: [SegmentFrame], pose: Pose) -> [simd_float4x4] {
        zip(rest, frames(pose)).map { transform(from: $0, to: $1) }
    }
}
