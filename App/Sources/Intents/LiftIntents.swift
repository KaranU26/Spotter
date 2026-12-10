import AppIntents
import Foundation
import SwiftData

// Siri, Spotlight and Shortcuts actions. They use the same database and workout session as the app.

nonisolated struct DatabaseUnavailableError: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource {
        "Spotter can't open your workouts right now. Open the app to fix it."
    }
}

nonisolated struct RoutineEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Routine"
    static let defaultQuery = RoutineQuery()

    var id: UUID
    var name: String
    var exerciseCount: Int

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(exerciseCount) exercises")
    }
}

nonisolated struct RoutineQuery: EntityQuery, EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [RoutineEntity] {
        await MainActor.run { RoutineQuery.all().filter { identifiers.contains($0.id) } }
    }

    func suggestedEntities() async throws -> [RoutineEntity] {
        await MainActor.run { RoutineQuery.all() }
    }

    func entities(matching string: String) async throws -> [RoutineEntity] {
        await MainActor.run { RoutineQuery.all().filter { $0.name.localizedCaseInsensitiveContains(string) } }
    }

    @MainActor
    static func all() -> [RoutineEntity] {
        guard let services = AppServices.current else { return [] }
        let context = services.container.mainContext
        let routines = (try? context.fetch(FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.name)]))) ?? []
        let entities = routines.map { RoutineEntity(id: $0.stableID(), name: $0.name, exerciseCount: $0.exercises.count) }
        if context.hasChanges { context.saveOrLog() }
        return entities
    }
}

/// "Start a workout in Spotter", "Start Push Day in Spotter"
struct StartWorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Workout"
    static let description = IntentDescription("Starts an empty workout, or one of your routines, in Spotter.")
    static let openAppWhenRun = true

    @Parameter(title: "Routine")
    var routine: RoutineEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Start \(\.$routine)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let services = AppServices.current else { throw DatabaseUnavailableError() }
        let session = services.session
        if session.isActive {
            session.isExpanded = true
            return .result(dialog: "You already have a workout going. Opening it.")
        }
        if let id = routine?.id, let found = Routines.find(id, in: services.container.mainContext) {
            session.start(found)
            return .result(dialog: "Starting \(found.name).")
        }
        session.startEmpty()
        return .result(dialog: "Workout started.")
    }
}

/// "Log my weight in Spotter"
struct LogBodyWeightIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Body Weight"
    // App Store processing rejects intent descriptions that contain "Apple" (ITMS-90626), so this says "the Health app".
    static let description = IntentDescription("Adds a weigh-in to Spotter (and the Health app, if syncing is on).")

    @Parameter(title: "Weight", unit: .kilograms)
    var weight: Measurement<UnitMass>

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$weight)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let kg = (weight.converted(to: .kilograms).value * 100).rounded() / 100
        guard kg > 20, kg < 400 else {
            throw $weight.needsValueError("That doesn't look right. What's your weight?")
        }
        guard let services = AppServices.current else { throw DatabaseUnavailableError() }
        let context = services.container.mainContext
        let measurement = BodyMeasurement(date: .now, kind: .weight, value: kg)
        context.insert(measurement)
        context.saveOrLog()
        BodyWeight.sync(context)
        await HealthSync.shared.save(measurement)
        let unit = WeightUnit(rawValue: UserDefaults.standard.string(forKey: WeightUnit.storageKey) ?? "kg") ?? .kg
        return .result(dialog: "Logged \(MeasurementKind.weight.format(kg, unit)).")
    }
}

/// "How's my week in Spotter"
nonisolated struct WeeklySummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "Training This Week"
    static let description = IntentDescription("Tells you how many workouts you've done this week, your volume and your streak.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        guard let services = AppServices.current else { throw DatabaseUnavailableError() }
        let context = services.container.mainContext
        let catalog = services.catalog
        let finished = (try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil }))) ?? []
        let start = Calendar.current.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        let week = finished.filter { $0.startedAt >= start }
        let bodyweight = UserDefaults.standard.double(forKey: BodyWeight.key)
        let unit = WeightUnit(rawValue: UserDefaults.standard.string(forKey: WeightUnit.storageKey) ?? "kg") ?? .kg
        let volume = unit.formatTotal(week.reduce(0) { $0 + $1.volume(catalog, bodyweight: bodyweight) })
        let streak = Stats.streak(finished)

        let dialog: String
        if week.isEmpty {
            dialog = streak > 0 ? "No workouts yet this week. Your streak is \(streak) week\(streak == 1 ? "" : "s"), so keep it going."
                                : "No workouts yet this week."
        } else {
            dialog = "\(week.count) workout\(week.count == 1 ? "" : "s") this week, \(volume) lifted. You're on a \(streak)-week streak."
        }
        return .result(value: week.count, dialog: IntentDialog(stringLiteral: dialog))
    }
}

nonisolated struct LiftShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartWorkoutIntent(),
                    phrases: ["Start a workout in \(.applicationName)",
                              "Start \(\.$routine) in \(.applicationName)",
                              "Start my \(\.$routine) workout in \(.applicationName)"],
                    shortTitle: "Start Workout",
                    systemImageName: "dumbbell.fill")
        AppShortcut(intent: LogBodyWeightIntent(),
                    phrases: ["Log my weight in \(.applicationName)", "Log body weight in \(.applicationName)"],
                    shortTitle: "Log Weight",
                    systemImageName: "scalemass.fill")
        AppShortcut(intent: WeeklySummaryIntent(),
                    phrases: ["How's my training week in \(.applicationName)", "My week in \(.applicationName)"],
                    shortTitle: "This Week",
                    systemImageName: "chart.bar.fill")
    }
}
