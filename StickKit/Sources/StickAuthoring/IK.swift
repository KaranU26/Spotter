import simd

/// Smooth 0→1 ramp with zero speed at both ends.
public func easeInOut(_ t: Float) -> Float {
    let u = min(max(t, 0), 1)
    return u * u * (3 - 2 * u)
}

/// Quintic ease (6t⁵ − 15t⁴ + 10t³). Like `easeInOut`, but acceleration also starts and ends at zero,
/// so a move gathers speed and settles the way a body does instead of jolting into motion.
public func smootherstep(_ t: Float) -> Float {
    let u = min(max(t, 0), 1)
    return u * u * u * (u * (u * 6 - 15) + 10)
}

public func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
