import simd

public enum IK {
    /// Places the middle joint of a two-bone chain (elbow or knee) so that
    /// root→middle is `upper` long and middle→target is `lower` long.
    /// The joint bends towards `pole`. Out-of-reach targets get the chain fully stretched toward them.
    public static func twoBone(root a: SIMD3<Float>, target c: SIMD3<Float>, upper: Float, lower: Float, pole: SIMD3<Float>) -> SIMD3<Float> {
        let toTarget = c - a
        let rawDistance = simd_length(toTarget)
        guard rawDistance > 1e-5 else { return a + simd_normalize(pole) * upper }
        let direction = toTarget / rawDistance
        let distance = min(max(rawDistance, abs(upper - lower) + 1e-4), upper + lower - 1e-4)

        // Law of cosines: how far along the root→target line the joint sits, and how far off it.
        let along = (upper * upper - lower * lower + distance * distance) / (2 * distance)
        let off = (max(upper * upper - along * along, 0)).squareRoot()

        var bend = pole - direction * simd_dot(pole, direction)
        if simd_length(bend) < 1e-5 {
            bend = simd_cross(direction, abs(direction.y) < 0.9 ? [0, 1, 0] : [1, 0, 0])
        }
        return a + direction * along + simd_normalize(bend) * off
    }
}
