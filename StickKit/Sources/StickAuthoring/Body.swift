import simd

/// Segment lengths shared by every exercise, in metres.
/// Keeping these fixed is what makes the figure look the same in every animation.
public enum Body {
    public static let upperArm: Float = 0.29
    public static let forearm: Float = 0.26
    public static let thigh: Float = 0.43
    public static let shin: Float = 0.42
    public static let foot: Float = 0.14

    public static let hipHalfWidth: Float = 0.10
    public static let shoulderHalfWidth: Float = 0.19
    /// Pelvis joint sits this far above the hip line, along the torso.
    public static let pelvisAboveHips: Float = 0.06
    public static let pelvisToChest: Float = 0.31
    public static let chestToShoulders: Float = 0.10
    public static let chestToNeck: Float = 0.16
    public static let neckToHead: Float = 0.16
}
