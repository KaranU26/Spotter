import Foundation
import SwiftData

/// What a body measurement measures. Values are stored in kg, % or cm.
enum MeasurementKind: String, CaseIterable, Identifiable, Codable {
    case weight, bodyFat, neck, shoulders, chest, waist, hips
    case leftArm, rightArm, leftThigh, rightThigh, leftCalf, rightCalf

    var id: String { rawValue }

    var title: String {
        switch self {
        case .weight: "Body weight"
        case .bodyFat: "Body fat"
        case .neck: "Neck"
        case .shoulders: "Shoulders"
        case .chest: "Chest"
        case .waist: "Waist"
        case .hips: "Hips"
        case .leftArm: "Left arm"
        case .rightArm: "Right arm"
        case .leftThigh: "Left thigh"
        case .rightThigh: "Right thigh"
        case .leftCalf: "Left calf"
        case .rightCalf: "Right calf"
        }
    }

    var systemImage: String {
        switch self {
        case .weight: "scalemass"
        case .bodyFat: "percent"
        default: "ruler"
        }
    }

    var isLength: Bool { self != .weight && self != .bodyFat }

    /// For most measurements going down is good (waist), for some going up is (arms). Weight is neutral.
    var lowerIsBetter: Bool? {
        switch self {
        case .weight: nil
        case .bodyFat, .waist, .hips: true
        default: false
        }
    }

    func unitLabel(_ unit: WeightUnit) -> String {
        switch self {
        case .weight: unit.rawValue
        case .bodyFat: "%"
        default: unit == .kg ? "cm" : "in"
        }
    }

    /// Stored value → display value.
    func display(_ stored: Double, _ unit: WeightUnit) -> Double {
        switch self {
        case .weight: unit.fromKg(stored)
        case .bodyFat: stored
        default: unit == .kg ? stored : stored / 2.54
        }
    }

    /// Display value → stored value.
    func store(_ shown: Double, _ unit: WeightUnit) -> Double {
        switch self {
        case .weight: unit.toKg(shown)
        case .bodyFat: shown
        default: unit == .kg ? shown : shown * 2.54
        }
    }

    func format(_ stored: Double, _ unit: WeightUnit) -> String {
        let shown = display(stored, unit)
        let number = shown.formatted(.number.precision(.fractionLength(0...1)))
        return self == .bodyFat ? "\(number)%" : "\(number) \(unitLabel(unit))"
    }
}

@Model
final class BodyMeasurement {
    var date: Date
    var kindRaw: String
    /// kg for weight, % for body fat, cm for lengths.
    var value: Double
    /// Read from Apple Health (another app or a scale wrote it), so never written back there.
    var fromHealth: Bool = false

    init(date: Date, kind: MeasurementKind, value: Double, fromHealth: Bool = false) {
        self.date = date
        self.kindRaw = kind.rawValue
        self.value = value
        self.fromHealth = fromHealth
    }

    /// Identifies this weigh-in in Apple Health.
    var healthSyncID: String { "lift-\(kindRaw)-\(Int(date.timeIntervalSince1970))" }

    var kind: MeasurementKind { MeasurementKind(rawValue: kindRaw) ?? .weight }
}

@Model
final class ProgressPhoto {
    var date: Date
    var note: String = ""
    /// JPEG, at most 1600 px on the long side. Kept outside the database file.
    @Attribute(.externalStorage) var imageData: Data

    init(date: Date, imageData: Data) {
        self.date = date
        self.imageData = imageData
    }
}

enum BodyWeight {
    static let key = "bodyweight"

    /// Keeps the "bodyweight" setting (used for volume of bodyweight exercises) equal to the latest weigh-in.
    @MainActor
    static func sync(_ context: ModelContext) {
        let weight = MeasurementKind.weight.rawValue
        var descriptor = FetchDescriptor<BodyMeasurement>(predicate: #Predicate { $0.kindRaw == weight },
                                                          sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 1
        if let latest = try? context.fetch(descriptor).first {
            UserDefaults.standard.set(latest.value, forKey: key)
        }
    }

    /// One-time: turn a body weight typed into Settings before measurements existed into a first entry.
    @MainActor
    static func migrateSetting(_ context: ModelContext) {
        let stored = UserDefaults.standard.double(forKey: key)
        guard stored > 0, (try? context.fetchCount(FetchDescriptor<BodyMeasurement>())) == 0 else { return }
        context.insert(BodyMeasurement(date: .now, kind: .weight, value: stored))
        context.saveOrLog()
    }
}
