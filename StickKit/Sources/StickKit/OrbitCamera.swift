import Foundation
import simd

/// Camera that circles a target point. Yaw 0 looks at the figure's front.
public struct OrbitCamera: Sendable {
    public var target: SIMD3<Float>
    public var yaw: Float
    public var pitch: Float
    public var distance: Float
    public var fovY: Float

    public static let pitchRange: ClosedRange<Float> = 0.02...1.35
    public static let distanceRange: ClosedRange<Float> = 1.5...10

    public init(target: SIMD3<Float> = [0, 0.85, 0], yaw: Float = 0.6, pitch: Float = 0.22, distance: Float = 4.6, fovY: Float = 30 * .pi / 180) {
        self.target = target
        self.yaw = yaw
        self.pitch = pitch
        self.distance = distance
        self.fovY = fovY
    }

    public var eye: SIMD3<Float> {
        target + distance * SIMD3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw))
    }

    /// Drag in points: sideways spins, vertical tilts.
    public mutating func orbit(dx: Float, dy: Float) {
        yaw -= dx * 0.009
        pitch = (pitch + dy * 0.009).clamped(to: Self.pitchRange)
    }

    /// factor < 1 moves closer.
    public mutating func zoom(by factor: Float) {
        distance = (distance * factor).clamped(to: Self.distanceRange)
    }

    public var viewMatrix: simd_float4x4 {
        let e = eye
        let f = simd_normalize(target - e)
        let s = simd_normalize(simd_cross(f, [0, 1, 0]))
        let u = simd_cross(s, f)
        return simd_float4x4(columns: (
            [s.x, u.x, -f.x, 0],
            [s.y, u.y, -f.y, 0],
            [s.z, u.z, -f.z, 0],
            [-simd_dot(s, e), -simd_dot(u, e), simd_dot(f, e), 1]
        ))
    }

    /// Right-handed perspective with Metal's 0...1 depth range.
    public func projection(aspect: Float, near: Float = 0.05, far: Float = 50) -> simd_float4x4 {
        let y = 1 / tan(fovY * 0.5)
        let x = y / aspect
        let z = far / (near - far)
        return simd_float4x4(columns: (
            [x, 0, 0, 0],
            [0, y, 0, 0],
            [0, 0, z, -1],
            [0, 0, z * near, 0]
        ))
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
