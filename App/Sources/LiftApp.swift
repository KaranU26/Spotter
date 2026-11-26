import SwiftData
import SwiftUI

@main
struct LiftApp: App {
    let container: ModelContainer
    @State private var catalog: ExerciseCatalog
    @State private var session: WorkoutSession

    init() {
        let container: ModelContainer
        do {
            container = try ModelContainer(for: Schema(AppSchema.models))
        } catch {
            fatalError("Couldn't open the workout database: \(error)")
        }
        self.container = container
        let catalog = ExerciseCatalog()
        catalog.reloadCustom(from: container.mainContext)
        BodyWeight.migrateSetting(container.mainContext)
        _catalog = State(initialValue: catalog)
        _session = State(initialValue: WorkoutSession(context: container.mainContext, catalog: catalog))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(catalog)
                .environment(session)
                .tint(Theme.accent)
                .preferredColorScheme(.dark)
        }
        .modelContainer(container)
    }
}

enum Theme {
    static let accent = Color(red: 0.18, green: 0.49, blue: 0.98)
    static let gold = Color(red: 1.0, green: 0.76, blue: 0.2)
    static let card = Color(.secondarySystemGroupedBackground)
    static let background = Color(.systemGroupedBackground)
}
