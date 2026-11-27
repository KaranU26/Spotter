import Foundation
import simd

/// The skinned athlete: a mesh in its rest pose, the rest positions of our 18 joints on it, and per
/// vertex which body segments move it and which muscle it belongs to. Built by `stick-body` from
/// MakeHuman's CC0 assets and bundled as `athlete.body` (see Exercises/Model/README.md).
public struct BodyModel: Sendable {
    /// One vertex, laid out exactly as the GPU reads it (40 bytes).
    public struct Vertex: Sendable {
        public var position: (Float, Float, Float)
        public var normal: (Float, Float, Float)
        /// Up to four `BodySegment` indices…
        public var segments: (UInt8, UInt8, UInt8, UInt8)
        /// …and their weights out of 255.
        public var weights: (UInt8, UInt8, UInt8, UInt8)
        /// `MuscleTag` raw value, 0 for none.
        public var tag: UInt8
        /// How strongly this vertex shows its muscle's highlight, out of 255 (soft edges).
        public var tagWeight: UInt8
        /// How far the surface folds inward here, out of 255; darkens creases between muscles.
        public var cavity: UInt8
        public var material: UInt8
        /// Signed distance into the shorts, 128 = the hem (above is covered). Interpolated and cut per pixel,
        /// so the shorts are painted on the body with a crisp edge in any pose.
        public var shorts: UInt8
        /// 1 on the left hand's moving parts, 2 on the right's: these blend towards `BodyModel.open` as the hand opens.
        public var hand: UInt8 = 0
        /// Signed distance into dark paint (the hair, brows, lash lines, between the lips and inside the nostrils),
        /// 128 = the edge, ±127 = ±3 cm. Cut per pixel like the shorts.
        public var hair: UInt8 = 0
        var pad: UInt8 = 0

        public init(position: SIMD3<Float>, normal: SIMD3<Float>, segments: (UInt8, UInt8, UInt8, UInt8),
                    weights: (UInt8, UInt8, UInt8, UInt8), tag: UInt8, tagWeight: UInt8, cavity: UInt8, material: Material,
                    shorts: UInt8 = 0, hand: UInt8 = 0, hair: UInt8 = 0) {
            self.shorts = shorts
            self.hand = hand
            self.hair = hair
            self.position = (position.x, position.y, position.z)
            self.normal = (normal.x, normal.y, normal.z)
            self.segments = segments
            self.weights = weights
            self.tag = tag
            self.tagWeight = tagWeight
            self.cavity = cavity
            self.material = material.rawValue
        }
    }

    public enum Material: UInt8, Sendable {
        case skin, shorts, eyes, hair
    }

    public var restPose: Pose
    /// Centre of each closed fist's grip (left, right) in the rest pose: where a bar passes through.
    public var fistCenter: [SIMD3<Float>]
    /// Each fist's knuckle line, index to little finger (left, right), in the rest pose.
    public var knuckleAxis: [SIMD3<Float>]
    /// Open hands in the rest pose (left, right): the way each palm faces and the way its fingers point.
    public var openPalm: [SIMD3<Float>]
    public var openFingers: [SIMD3<Float>]
    public var vertices: [Vertex]
    public var indices: [UInt16]
    /// The open hand: rest position and normal of every vertex marked `hand`, keyed by vertex index.
    /// `vertices` holds the closed fist.
    public var open: [UInt16: (position: SIMD3<Float>, normal: SIMD3<Float>)]

    public var restFrames: [SegmentFrame] { BodyRig.frames(restPose) }

    /// How far each fist's grip centre sits beyond its wrist joint.
    public var fistReach: Float {
        (simd_distance(fistCenter[0], restPose[.wristL]) + simd_distance(fistCenter[1], restPose[.wristR])) / 2
    }

    static let magic: UInt32 = 0x5944_424C  // "LBDY"
    static let version: UInt32 = 5

    public init(restPose: Pose, fistCenter: [SIMD3<Float>], knuckleAxis: [SIMD3<Float>], openPalm: [SIMD3<Float>],
                openFingers: [SIMD3<Float>], vertices: [Vertex], indices: [UInt16],
                open: [UInt16: (position: SIMD3<Float>, normal: SIMD3<Float>)]) {
        self.restPose = restPose
        self.fistCenter = fistCenter
        self.knuckleAxis = knuckleAxis
        self.openPalm = openPalm
        self.openFingers = openFingers
        self.vertices = vertices
        self.indices = indices
        self.open = open
    }

    /// Every vertex's open-hand position and normal (the fist's own for vertices that don't move), for the GPU.
    public var openVertices: [SIMD4<Float>] {
        var out: [SIMD4<Float>] = []
        out.reserveCapacity(vertices.count * 2)
        for (i, v) in vertices.enumerated() {
            let o = open[UInt16(i)]
            let p = o?.position ?? SIMD3(v.position.0, v.position.1, v.position.2)
            let n = o?.normal ?? SIMD3(v.normal.0, v.normal.1, v.normal.2)
            out += [SIMD4(p, 0), SIMD4(n, 0)]
        }
        return out
    }

    public func encoded() -> Data {
        var data = Data()
        func put<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        put(Self.magic)
        put(Self.version)
        put(UInt32(vertices.count))
        put(UInt32(indices.count))
        for p in restPose.points + fistCenter + knuckleAxis + openPalm + openFingers { put(p.x); put(p.y); put(p.z) }
        vertices.withUnsafeBytes { data.append(contentsOf: $0) }
        indices.withUnsafeBytes { data.append(contentsOf: $0) }
        put(UInt32(open.count))
        for (i, o) in open.sorted(by: { $0.key < $1.key }) {
            put(UInt32(i))
            for p in [o.position, o.normal] { put(p.x); put(p.y); put(p.z) }
        }
        return data
    }

    public init?(data: Data) {
        guard MemoryLayout<Vertex>.stride == 40 else { return nil }
        var offset = 0
        func take<T>(_: T.Type) -> T? {
            let size = MemoryLayout<T>.size
            guard offset + size <= data.count else { return nil }
            defer { offset += size }
            return data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self) }
        }
        guard take(UInt32.self) == Self.magic, take(UInt32.self) == Self.version,
              let vertexCount = take(UInt32.self), let indexCount = take(UInt32.self) else { return nil }
        var points: [SIMD3<Float>] = []
        for _ in 0..<(Joint.allCases.count + 8) {
            guard let x = take(Float.self), let y = take(Float.self), let z = take(Float.self) else { return nil }
            points.append([x, y, z])
        }
        let n = Joint.allCases.count
        fistCenter = [points[n], points[n + 1]]
        knuckleAxis = [points[n + 2], points[n + 3]]
        openPalm = [points[n + 4], points[n + 5]]
        openFingers = [points[n + 6], points[n + 7]]
        points = Array(points.prefix(n))
        let vertexBytes = Int(vertexCount) * 40, indexBytes = Int(indexCount) * 2
        guard offset + vertexBytes + indexBytes <= data.count else { return nil }
        vertices = data[(data.startIndex + offset)..<(data.startIndex + offset + vertexBytes)].withUnsafeBytes {
            Array($0.bindMemory(to: Vertex.self))
        }
        offset += vertexBytes
        indices = data[(data.startIndex + offset)..<(data.startIndex + offset + indexBytes)].withUnsafeBytes {
            Array($0.bindMemory(to: UInt16.self))
        }
        offset += indexBytes
        guard let openCount = take(UInt32.self) else { return nil }
        var open: [UInt16: (position: SIMD3<Float>, normal: SIMD3<Float>)] = [:]
        for _ in 0..<openCount {
            var f: [Float] = []
            guard let i = take(UInt32.self), i < vertexCount else { return nil }
            for _ in 0..<6 {
                guard let x = take(Float.self) else { return nil }
                f.append(x)
            }
            open[UInt16(i)] = ([f[0], f[1], f[2]], [f[3], f[4], f[5]])
        }
        guard offset == data.count else { return nil }
        self.open = open
        restPose = Pose(points: points)
    }

    /// The bundled athlete, or nil if this build doesn't include one (the shape figure is drawn instead).
    public static let athlete: BodyModel? = {
        guard let url = Bundle.module.url(forResource: "athlete", withExtension: "body"),
              let data = try? Data(contentsOf: url) else { return nil }
        return BodyModel(data: data)
    }()
}
