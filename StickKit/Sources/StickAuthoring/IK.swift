import simd

/// Smooth 0→1 ramp with zero speed at both ends.
public func easeInOut(_ t: Float) -> Float {
    let u = min(max(t, 0), 1)
    return u * u * (3 - 2 * u)
}

public func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
