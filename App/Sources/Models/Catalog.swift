import Foundation
import Observation
import StickKit
import SwiftData

/// How sets of an exercise are logged.
enum Tracking: String, Codable, CaseIterable, Identifiable {
    /// kg × reps
    case weightReps
    /// bodyweight reps
    case reps
    /// bodyweight + added kg × reps
    case weightedReps
    /// bodyweight − assistance kg × reps (assisted pull-up machine, bands)
    case assistedReps
    /// seconds
    case duration
    /// distance + time (rower, bike, carries)
    case distanceDuration

    var id: String { rawValue }

    var label: String {
        switch self {
        case .weightReps: "Weight & reps"
        case .reps: "Bodyweight reps"
        case .weightedReps: "Weighted bodyweight"
        case .assistedReps: "Assisted bodyweight"
        case .duration: "Duration"
        case .distanceDuration: "Distance & duration"
        }
    }

    var usesWeight: Bool { self == .weightReps || self == .weightedReps || self == .assistedReps }
}

/// One exercise from the bundled catalog.json (written by stick-bake), or one the user made.
struct ExerciseInfo: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let equipment: String
    let muscle: String
    let secondary: [String]
    let instructions: [String]
    let tracking: Tracking
    /// Animation file in the bundle; empty when the exercise has none.
    let file: String
    let duration: Float
    let thumbnail: Float
    /// Starting camera angle, radians.
    let cameraYaw: Float
    let cameraPitch: Float
    var isCustom = false
    /// A custom exercise hidden from the library and picker. History and routines still resolve it.
    var isArchived = false

    private enum CodingKeys: String, CodingKey {
        case id, name, equipment, muscle, secondary, instructions, tracking, file, duration, thumbnail, cameraYaw, cameraPitch
    }

    var equipmentName: String { Muscles.equipmentName(equipment) }
    var muscleName: String { Muscles.name(muscle) }
    var group: MuscleGroup { MuscleGroup(muscle: muscle) }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.name == b.name && a.file == b.file && a.isArchived == b.isArchived }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    init(custom: CustomExercise, animation base: ExerciseInfo?) {
        id = custom.id
        name = custom.name
        equipment = custom.equipment
        muscle = custom.muscle
        secondary = custom.secondary
        instructions = custom.notes.isEmpty ? [] : custom.notes.components(separatedBy: "\n").filter { !$0.isEmpty }
        tracking = custom.tracking
        file = base?.file ?? ""
        duration = base?.duration ?? 1
        thumbnail = base?.thumbnail ?? 0
        cameraYaw = base?.cameraYaw ?? 0.7
        cameraPitch = base?.cameraPitch ?? 0.2
        isCustom = true
        isArchived = custom.isArchived
    }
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
    static let all = ["abdominals", "abductors", "adductors", "biceps", "calves", "chest", "forearms", "glutes",
                      "hamstrings", "lats", "lower_back", "quadriceps", "shoulders", "traps", "triceps", "upper_back",
                      "full_body", "cardio"]
    static let equipment = ["barbell", "dumbbell", "kettlebell", "machine", "cable", "bodyweight", "plate", "band", "other"]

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
    /// Built-in and active custom exercises, sorted by name. Archived ones are left out; look them up by id.
    private(set) var exercises: [ExerciseInfo] = []
    /// Archived custom exercises, sorted by name.
    private(set) var archived: [ExerciseInfo] = []
    private(set) var builtIn: [ExerciseInfo] = []
    private var byID: [String: ExerciseInfo] = [:]
    @ObservationIgnored private var animations: [String: StickAnimation] = [:]
    private let folder: URL?

    init(bundle: Bundle = .main) {
        folder = bundle.url(forResource: "Baked", withExtension: nil)
        guard let folder,
              let data = try? Data(contentsOf: folder.appendingPathComponent("catalog.json")),
              let list = try? JSONDecoder().decode([ExerciseInfo].self, from: data)
        else { return }
        builtIn = Self.sorted(list)
        rebuild(custom: [])
    }

    /// Merges the user's own exercises in. Call after creating, editing or deleting one.
    func reloadCustom(from context: ModelContext) {
        let customs: [CustomExercise]
        do {
            customs = try context.fetch(FetchDescriptor<CustomExercise>())
        } catch {
            // Keep the current custom list rather than replacing it with an empty one.
            print("⚠️ Couldn't reload custom exercises: \(error)")
            return
        }
        let builtInByID = Dictionary(uniqueKeysWithValues: builtIn.map { ($0.id, $0) })
        rebuild(custom: customs.map { ExerciseInfo(custom: $0, animation: $0.animationID.flatMap { builtInByID[$0] }) })
    }

    private func rebuild(custom: [ExerciseInfo]) {
        exercises = Self.sorted(builtIn + custom.filter { !$0.isArchived })
        archived = Self.sorted(custom.filter(\.isArchived))
        byID = Dictionary((exercises + archived).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private static func sorted(_ list: [ExerciseInfo]) -> [ExerciseInfo] {
        list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    subscript(id: String) -> ExerciseInfo? { byID[id] }

    /// Name for an id, even if the exercise has since been deleted.
    func name(_ id: String) -> String {
        byID[id]?.name ?? (id.hasPrefix("custom-") ? "Deleted exercise" : id)
    }

    var equipmentOptions: [String] { Array(Set(exercises.map(\.equipment))).sorted() }
    var muscleOptions: [String] { Array(Set(exercises.map(\.muscle))).sorted() }

    /// Decoded animation, cached after the first load. Nil for custom exercises without one.
    func animation(for info: ExerciseInfo) -> StickAnimation? {
        guard !info.file.isEmpty else { return nil }
        if let cached = animations[info.file] { return cached }
        guard let folder, let animation = try? StickAnimation(contentsOf: folder.appendingPathComponent(info.file)) else { return nil }
        animations[info.file] = animation
        return animation
    }
}
