import CoreHaptics
import UIKit

/// The app's haptic vocabulary. Small, quick taps for touching things; distinct patterns for the
/// moments that matter: starting, ticking a set, rest ending, a new record, finishing.
/// Everything goes through here so Settings › Haptic feedback can turn it all off.
@MainActor
enum Haptics {
    static let enabledKey = "hapticsEnabled"

    static var enabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let selection = UISelectionFeedbackGenerator()
    private static let notification = UINotificationFeedbackGenerator()
    private static var engine: CHHapticEngine? = {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics, let engine = try? CHHapticEngine() else { return nil }
        engine.isAutoShutdownEnabled = true
        engine.resetHandler = { try? engine.start() }
        return engine
    }()

    // MARK: Touch

    /// A button or card going down under a finger.
    static func press() { guard enabled else { return }; soft.impactOccurred(intensity: 0.55) }
    /// A tap that does something small (opening a sheet, a key on the keypad).
    static func tap() { guard enabled else { return }; light.impactOccurred() }
    /// Moving between options: tabs, chips, segments, pickers, toggles.
    static func select() { guard enabled else { return }; selection.selectionChanged() }

    // MARK: Results

    static func success() { guard enabled else { return }; notification.notificationOccurred(.success) }
    static func warn() { guard enabled else { return }; notification.notificationOccurred(.warning) }
    static func error() { guard enabled else { return }; notification.notificationOccurred(.error) }

    // MARK: Workout moments

    /// A set ticked: one crisp, satisfying click.
    static func setDone() { guard enabled else { return }; rigid.impactOccurred(intensity: 0.9) }

    /// A workout starting: a quick build-up into a firm tap.
    static func start() {
        play([(0, 0.35, 0.3), (0.07, 0.55, 0.45), (0.14, 1.0, 0.7)]) { medium.impactOccurred() }
    }

    /// Rest over: a firm "ba-dum", so you feel it with the phone on the bench.
    static func restOver() {
        play([(0, 1.0, 0.8), (0.16, 1.0, 0.8)]) { notification.notificationOccurred(.warning) }
    }

    /// A new personal record: two sharp taps and a long, bright buzz.
    static func record() {
        play([(0, 0.8, 0.9), (0.09, 1.0, 1.0)], continuous: (0.2, 0.35, 0.6, 0.7)) { notification.notificationOccurred(.success) }
    }

    /// Workout finished: a rising run of taps that lands on a big one.
    static func celebrate() {
        play([(0, 0.3, 0.3), (0.08, 0.45, 0.4), (0.16, 0.6, 0.5), (0.24, 0.8, 0.6), (0.36, 1.0, 0.85)],
             continuous: (0.36, 0.3, 0.5, 0.4)) { notification.notificationOccurred(.success) }
    }

    /// Something deleted: a dull thud.
    static func remove() { guard enabled else { return }; medium.impactOccurred(intensity: 0.7) }

    /// Taps as (time, intensity, sharpness), plus an optional (time, duration, intensity, sharpness) buzz.
    /// Falls back to `fallback` on hardware without Core Haptics.
    private static func play(_ taps: [(Double, Float, Float)], continuous: (Double, Double, Float, Float)? = nil,
                             fallback: () -> Void) {
        guard enabled else { return }
        guard let engine else { return fallback() }
        var events = taps.map { time, intensity, sharpness in
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
            ], relativeTime: time)
        }
        if let (time, duration, intensity, sharpness) = continuous {
            events.append(CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
            ], relativeTime: time, duration: duration))
        }
        do {
            try engine.start()
            let player = try engine.makePlayer(with: CHHapticPattern(events: events, parameters: []))
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            fallback()
        }
    }
}
