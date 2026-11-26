import simd

/// Reusable props built from primitives. Each takes the points the figure holds or sits on.
public enum Equipment {
    /// Olympic bar centred on `center` running along `axis`, with one blue plate per side.
    public static func barbell(center c: SIMD3<Float>, axis: SIMD3<Float> = [1, 0, 0], plateRadius: Float = 0.225) -> [Shape] {
        let a = simd_normalize(axis)
        var shapes: [Shape] = [
            .cylinder(c - a * 1.05, c + a * 1.05, radius: 0.016, color: Palette.steel),
        ]
        for side in [Float(1), -1] {
            let x = { (d: Float) in c + a * (side * d) }
            shapes.append(.cylinder(x(0.68), x(0.98), radius: 0.026, color: Palette.steel))   // sleeve
            shapes.append(.cylinder(x(0.70), x(0.78), radius: plateRadius, color: Palette.accent))
            shapes.append(.cylinder(x(0.78), x(0.81), radius: 0.04, color: Palette.steel))    // collar
        }
        return shapes
    }

    /// Dumbbell centred in the hand, handle running along `axis`.
    public static func dumbbell(center c: SIMD3<Float>, axis: SIMD3<Float> = [1, 0, 0]) -> [Shape] {
        let a = simd_normalize(axis)
        return [
            .cylinder(c - a * 0.075, c + a * 0.075, radius: 0.016, color: Palette.steel),
            .cylinder(c + a * 0.075, c + a * 0.125, radius: 0.058, color: Palette.accent),
            .cylinder(c - a * 0.125, c - a * 0.075, radius: 0.058, color: Palette.accent),
        ]
    }

    /// Kettlebell gripped at `handle`, bell hanging on the side away from `hangingAwayFrom`.
    public static func kettlebell(handle h: SIMD3<Float>, hangingAwayFrom other: SIMD3<Float>) -> [Shape] {
        var down = h - other
        down = simd_length(down) > 1e-4 ? simd_normalize(down) : [0, -1, 0]
        var side = simd_cross(down, [0, 0, 1])
        if simd_length(side) < 1e-3 { side = simd_cross(down, [1, 0, 0]) }
        side = simd_normalize(side)
        let bell = h + down * 0.15
        return [
            .cylinder(h - side * 0.065, h + side * 0.065, radius: 0.013, color: Palette.steel),
            .capsule(h - side * 0.065, h + down * 0.07 - side * 0.055, radius: 0.013, color: Palette.steel),
            .capsule(h + side * 0.065, h + down * 0.07 + side * 0.055, radius: 0.013, color: Palette.steel),
            .sphere(bell, radius: 0.095, color: Palette.accent),
        ]
    }

    /// Upright bench (seat + back pad on a steel frame), seat centred at the origin.
    public static func uprightBench(seatHeight: Float = 0.47) -> [Shape] {
        let seatThickness: Float = 0.07
        let seatY = seatHeight - seatThickness / 2
        return [
            .box(center: [0, seatY, 0.02], size: [0.32, seatThickness, 0.40], color: Palette.pad),
            .box(center: [0, 0.93, -0.25], size: [0.30, 0.78, 0.07], color: Palette.pad),
            .box(center: [0, seatY / 2, 0.02], size: [0.06, seatY, 0.06], color: Palette.frame),
            .box(center: [0, 0.50, -0.31], size: [0.05, 1.0, 0.05], color: Palette.frame),
            .box(center: [0, 0.025, 0], size: [0.06, 0.05, 0.78], color: Palette.frame),
            .box(center: [0, 0.025, 0.33], size: [0.52, 0.05, 0.06], color: Palette.frame),
            .box(center: [0, 0.025, -0.33], size: [0.52, 0.05, 0.06], color: Palette.frame),
        ]
    }
}
