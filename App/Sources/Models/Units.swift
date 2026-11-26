import Foundation

/// Weights are stored in kg; this converts for display and input.
enum WeightUnit: String, CaseIterable, Identifiable {
    case kg, lb

    var id: String { rawValue }
    static let storageKey = "weightUnit"
    private static let poundsPerKg = 2.2046226218

    func fromKg(_ kg: Double) -> Double {
        self == .kg ? kg : kg * Self.poundsPerKg
    }

    func toKg(_ value: Double) -> Double {
        self == .kg ? value : value / Self.poundsPerKg
    }

    /// Distances follow the weight choice: km with kg, miles with lb.
    var distanceUnit: String { self == .kg ? "km" : "mi" }

    func fromMetres(_ metres: Double) -> Double { self == .kg ? metres / 1000 : metres / 1609.344 }
    func toMetres(_ value: Double) -> Double { self == .kg ? value * 1000 : value * 1609.344 }

    /// "62.5" style: up to two decimals, no trailing zeros.
    func number(_ kg: Double) -> String {
        Self.format(fromKg(kg))
    }

    /// "62.5 kg"
    func format(_ kg: Double) -> String {
        "\(number(kg)) \(rawValue)"
    }

    /// Estimates like 1RM, to one decimal: "91.8 kg".
    func formatEstimate(_ kg: Double) -> String {
        "\(fromKg(kg).formatted(.number.precision(.fractionLength(0...1)))) \(rawValue)"
    }

    /// Big totals like volume: "12,450 kg".
    func formatTotal(_ kg: Double) -> String {
        "\(fromKg(kg).formatted(.number.precision(.fractionLength(0)))) \(rawValue)"
    }

    static func format(_ value: Double) -> String {
        // Round to 2 dp to hide kg↔lb conversion noise.
        let rounded = (value * 100).rounded() / 100
        return rounded.formatted(.number.precision(.fractionLength(0...2)))
    }
}

enum Durations {
    /// 3725 → "1h 2m", 754 → "12m"
    static func short(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        let h = s / 3600, m = (s % 3600) / 60
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m" }
        return "\(s % 60)s"
    }

    /// 95 → "1:35"
    static func clock(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
