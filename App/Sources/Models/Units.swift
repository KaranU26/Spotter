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

/// Text for number fields the user edits: no grouping, locale decimal mark ("62,5" in German, "62.5" in English),
/// at most two decimals. `WeightUnit.format` is for display and must not be parsed.
enum EditableNumber {
    private static let posix = Locale(identifier: "en_US_POSIX")

    /// The decimal mark editable text uses: the locale's when it's "," or ".", else ".".
    static func decimalSeparator(_ locale: Locale = .current) -> String {
        let separator = locale.decimalSeparator ?? "."
        return separator == "," ? "," : "."
    }

    /// 62.5 → "62,5" (de) / "62.5" (en); 1250 → "1250"; 100.0 → "100"; 0.3333 → "0.33". Rounds to 2 dp like WeightUnit.
    static func format(_ value: Double, locale: Locale = .current) -> String {
        format(value, separator: decimalSeparator(locale))
    }

    /// Same, with an explicit decimal mark ("," or ".").
    static func format(_ value: Double, separator: String) -> String {
        let rounded = (value * 100).rounded() / 100
        let text = rounded.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(posix))
        return separator == "." ? text : text.replacingOccurrences(of: ".", with: separator)
    }

    /// Accepts ASCII digits with at most one decimal mark, "," or ".". Leading/trailing whitespace is ignored.
    /// "62,5" and "62.5" → 62.5, ".5" → 0.5, "5." → 5. Returns nil for "", "–", "1.2.3", "1,2.5", "abc", "-3", or a non-finite value.
    static func parse(_ text: String) -> Double? {
        let normalized = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard normalized.contains(where: \.isNumber),
              normalized.allSatisfy({ ($0.isASCII && $0.isNumber) || $0 == "." }),
              normalized.filter({ $0 == "." }).count <= 1,
              let value = Double(normalized), value.isFinite else { return nil }
        return value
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
