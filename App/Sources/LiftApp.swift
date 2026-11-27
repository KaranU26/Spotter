import SwiftData
import SwiftUI

/// The app's long-lived objects, shared by the UI and by Siri / Shortcuts actions
/// (which can run with no window on screen).
@MainActor
enum AppServices {
    static let container: ModelContainer = {
        do {
            return try ModelContainer(for: Schema(AppSchema.models))
        } catch {
            fatalError("Couldn't open the workout database: \(error)")
        }
    }()

    static let catalog: ExerciseCatalog = {
        let catalog = ExerciseCatalog()
        catalog.reloadCustom(from: container.mainContext)
        BodyWeight.migrateSetting(container.mainContext)
        return catalog
    }()

    static let session = WorkoutSession(context: container.mainContext, catalog: catalog)
}

@main
struct LiftApp: App {
    @State private var catalog = AppServices.catalog
    @State private var session = AppServices.session

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(catalog)
                .environment(session)
                .tint(Theme.accent)
                .preferredColorScheme(.dark)
        }
        .modelContainer(AppServices.container)
    }
}

enum Theme {
    static let accent = Color(red: 0.18, green: 0.49, blue: 0.98)
    static let gold = Color(red: 1.0, green: 0.76, blue: 0.2)
    static let card = Color(.secondarySystemGroupedBackground)
    static let background = Color(.systemGroupedBackground)
}
