import Foundation

public enum RenderMode: Equatable, Sendable { case paused, onDemand, continuous }

public struct RenderPolicy: Sendable {
    /// - visible: the owner says it's on screen (`isActive`), it's in a window, and the app is active.
    /// - moving: an animation is playing (`animation != nil && playbackSpeed != 0`), or it spins (`idleSpin != 0`),
    ///   or the user touched it in the last 6 seconds (the spin eases back in over 5.5 s).
    public static func mode(visible: Bool, moving: Bool) -> RenderMode {
        if !visible { return .paused }
        return moving ? .continuous : .onDemand
    }

    /// 30 in Low Power Mode, else 120. Displays cap it at their own rate (60 on iPhones without ProMotion), and
    /// iPhones only go above 60 with `CADisableMinimumFrameDurationOnPhone` in the app's Info.plist.
    public static func framesPerSecond(lowPower: Bool) -> Int {
        lowPower ? 30 : 120
    }
}
