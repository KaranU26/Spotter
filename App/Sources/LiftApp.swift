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
    @AppStorage(AppearanceMode.key) private var appearance: AppearanceMode = .light

    init() {
        Appearance.apply()
        DataRevision.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(catalog)
                .environment(session)
                .environment(DataRevision.shared)
                .tint(Theme.chalk)
                .preferredColorScheme(appearance.scheme)
        }
        .modelContainer(AppServices.container)
    }
}
