import Metal
import simd

/// CPU-side mesh: 7 floats per vertex (position, normal, capsule end) and 16-bit indices.
/// Matches `Vertex` in the shader.
struct MeshData {
    static let floatsPerVertex = 7

    var vertices: [Float] = []
    var indices: [UInt16] = []

    var vertexCount: Int { vertices.count / Self.floatsPerVertex }

    mutating func add(_ p: SIMD3<Float>, normal n: SIMD3<Float>, end: Float = 0) -> UInt16 {
        let index = UInt16(vertexCount)
        vertices += [p.x, p.y, p.z, n.x, n.y, n.z, end]
        return index
    }

    /// Position as it would look with a straight section of length 2,
    /// so capsule triangles that are flat in local space still get a usable winding check.
    private func probe(_ i: UInt16) -> SIMD3<Float> {
        let b = Int(i) * Self.floatsPerVertex
        return [vertices[b], vertices[b + 1] + vertices[b + 6], vertices[b + 2]]
    }

    private func normal(_ i: UInt16) -> SIMD3<Float> {
        let b = Int(i) * Self.floatsPerVertex
        return [vertices[b + 3], vertices[b + 4], vertices[b + 5]]
    }

    /// Adds a triangle wound counter-clockwise as seen from outside, whatever order it's given in.
    mutating func triangle(_ a: UInt16, _ b: UInt16, _ c: UInt16) {
        let face = simd_cross(probe(b) - probe(a), probe(c) - probe(a))
        let outward = normal(a) + normal(b) + normal(c)
        if simd_dot(face, outward) >= 0 {
            indices += [a, b, c]
        } else {
            indices += [a, c, b]
        }
    }

    mutating func quad(_ a: UInt16, _ b: UInt16, _ c: UInt16, _ d: UInt16) {
        triangle(a, b, c)
        triangle(a, c, d)
    }

    // MARK: Primitives

    /// Unit sphere split at the equator: the top half carries end = +1, the bottom half end = -1.
    /// The shader pushes each half out by the capsule's half length, which stretches the
    /// equator seam into the straight section.
    static func capsule(segments: Int = 28, ringsPerHalf: Int = 10) -> MeshData {
        var mesh = MeshData()
        var rings: [[UInt16]] = []
        for (end, range) in [(Float(1), 0...ringsPerHalf), (Float(-1), 0...ringsPerHalf)] {
            for i in range {
                let t = Float(i) / Float(ringsPerHalf) * (.pi / 2)
                let theta = end > 0 ? t : .pi / 2 + t
                var ring: [UInt16] = []
                for j in 0..<segments {
                    let phi = Float(j) / Float(segments) * 2 * .pi
                    let p = SIMD3<Float>(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi))
                    ring.append(mesh.add(p, normal: p, end: end))
                }
                rings.append(ring)
            }
        }
        for r in 0..<(rings.count - 1) {
            let top = rings[r], bottom = rings[r + 1]
            for j in 0..<segments {
                let k = (j + 1) % segments
                mesh.quad(top[j], top[k], bottom[k], bottom[j])
            }
        }
        return mesh
    }

    /// Radius 1, from y = -1 to y = +1, with flat caps.
    static func cylinder(segments: Int = 32) -> MeshData {
        var mesh = MeshData()
        var top: [UInt16] = [], bottom: [UInt16] = []
        for j in 0..<segments {
            let phi = Float(j) / Float(segments) * 2 * .pi
            let n = SIMD3<Float>(cos(phi), 0, sin(phi))
            top.append(mesh.add([n.x, 1, n.z], normal: n))
            bottom.append(mesh.add([n.x, -1, n.z], normal: n))
        }
        for j in 0..<segments {
            let k = (j + 1) % segments
            mesh.quad(top[j], top[k], bottom[k], bottom[j])
        }
        for y in [Float(1), -1] {
            let n = SIMD3<Float>(0, y, 0)
            let center = mesh.add([0, y, 0], normal: n)
            var rim: [UInt16] = []
            for j in 0..<segments {
                let phi = Float(j) / Float(segments) * 2 * .pi
                rim.append(mesh.add([cos(phi), y, sin(phi)], normal: n))
            }
            for j in 0..<segments {
                mesh.triangle(center, rim[j], rim[(j + 1) % segments])
            }
        }
        return mesh
    }

    /// Cube from -1 to +1 with hard face normals.
    static func box() -> MeshData {
        var mesh = MeshData()
        let axes: [SIMD3<Float>] = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        for axis in 0..<3 {
            for sign in [Float(1), -1] {
                let n = axes[axis] * sign
                let u = axes[(axis + 1) % 3]
                let v = axes[(axis + 2) % 3]
                let a = mesh.add(n - u - v, normal: n)
                let b = mesh.add(n + u - v, normal: n)
                let c = mesh.add(n + u + v, normal: n)
                let d = mesh.add(n - u + v, normal: n)
                mesh.quad(a, b, c, d)
            }
        }
        return mesh
    }
}

/// Mesh uploaded to the GPU.
struct GPUMesh {
    let vertices: MTLBuffer
    let indices: MTLBuffer
    let indexCount: Int

    init?(_ data: MeshData, device: MTLDevice) {
        guard
            let v = data.vertices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }),
            let i = data.indices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) })
        else { return nil }
        vertices = v
        indices = i
        indexCount = data.indices.count
    }
}
