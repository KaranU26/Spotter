import Foundation
import Observation
import StickKit

/// How sets of an exercise are logged.
enum Tracking: String, Decodable {
    /// kg × reps
    case weightReps
    /// bodyweight reps
    case reps
    /// bodyweight + added kg × reps
    case weightedReps
    /// seconds
    case duration
}

/// One exercise from the bundled catalog.json (written by stick-bake).
struct ExerciseInfo: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let equipment: String
    let muscle: String
    let secondary: [String]
    let instructions: [String]
    let tracking: Tracking
    let file: String
    let duration: Float
    let thumbnail: Float
    /// Starting camera angle, radians.
    let cameraYaw: Float
    let cameraPitch: Float

    var equipmentName: String { Muscles.equipmentName(equipment) }
    var muscleName: String { Muscles.name(muscle) }
    var group: MuscleGroup { MuscleGroup(muscle: muscle) }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Body-part sections used to group the library.
enum MuscleGroup: String, CaseIterable, Identifiable {
    case chest, back, shoulders, arms, legs, core, fullBody

    var id: String { rawValue }

    init(muscle: String) {
        switch muscle {
        case "chest": self = .chest
        case "lats", "upper_back", "lower_back", "traps": self = .back
        case "shoulders": self = .shoulders
        case "biceps", "triceps", "forearms": self = .arms
        case "quadriceps", "hamstrings", "glutes", "calves", "adductors", "abductors": self = .legs
        case "abdominals": self = .core
        default: self = .fullBody
        }
    }

    var title: String {
        switch self {
        case .chest: "Chest"
        case .back: "Back"
        case .shoulders: "Shoulders"
        case .arms: "Arms"
        case .legs: "Legs"
        case .core: "Core"
        case .fullBody: "Full Body"
        }
    }
}

enum Muscles {
    static func name(_ slug: String) -> String {
        slug.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    static func equipmentName(_ slug: String) -> String {
        switch slug {
        case "bodyweight": "Bodyweight"
        case "other": "Other"
        default: slug.prefix(1).uppercased() + slug.dropFirst()
        }
    }
}

@MainActor
@Observable
final class ExerciseCatalog {
    private(set) var exercises: [ExerciseInfo] = []
    private var byID: [String: ExerciseInfo] = [:]
    private var animations: [String: StickAnimation] = [:]
    private let folder: URL?

    init(bundle: Bundle = .main) {
        folder = bundle.url(forResource: "Baked", withExtension: nil)
        guard let folder,
              let data = try? Data(contentsOf: folder.appendingPathComponent("catalog.json")),
              let list = try? JSONDecoder().decode([ExerciseInfo].self, from: data)
        else { return }
        exercises = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        byID = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
    }

    subscript(id: String) -> ExerciseInfo? { byID[id] }

    /// Name for an id even if the exercise was removed from the catalog.
    func name(_ id: String) -> String { byID[id]?.name ?? id }

    var equipmentOptions: [String] { Array(Set(exercises.map(\.equipment))).sorted() }
    var muscleOptions: [String] { Array(Set(exercises.map(\.muscle))).sorted() }

    /// Decoded animation, cached after the first load.
    func animation(for info: ExerciseInfo) -> StickAnimation? {
        if let cached = animations[info.id] { return cached }
        guard let folder, let animation = try? StickAnimation(contentsOf: folder.appendingPathComponent(info.file)) else { return nil }
        animations[info.id] = animation
        return animation
    }
}
