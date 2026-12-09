import SwiftData
import SwiftUI

/// The app's long-lived objects, shared by the UI and by Siri / Shortcuts actions
/// (which can run with no window on screen).
@MainActor
enum AppServices {
    struct Services {
        let container: ModelContainer
        let catalog: ExerciseCatalog
        let session: WorkoutSession
    }

    enum State {
        case ready(Services)
        case failed(DatabaseFailure)
    }

    /// Opened on first use (by the app or by a Siri / Shortcuts action).
    private(set) static var state: State = load()

    /// Nil while the database can't be opened.
    static var current: Services? { if case .ready(let services) = state { services } else { nil } }

    /// Tries again. Returns the new state (unchanged if already ready).
    @discardableResult
    static func retry() -> State {
        if case .ready = state { return state }
        #if DEBUG
        Database.simulateFailure = false
        #endif
        state = load()
        return state
    }

    /// Switches to a new, empty store file (`DatabaseLocation.startFresh`) and opens it. The old database files are
    /// left exactly as they are; only the saved name of the active store changes.
    @discardableResult
    static func startFresh() -> State {
        #if DEBUG
        let simulating = Database.simulateFailure
        Database.simulateFailure = false
        if !simulating { DatabaseLocation.startFresh() }
        #else
        DatabaseLocation.startFresh()
        #endif
        state = load()
        return state
    }

    private static func load() -> State {
        switch Database.open(url: DatabaseLocation.activeStoreURL()) {
        case let .failure(failure):
            return .failed(failure)
        case let .success(container):
            let context = container.mainContext
            StableIDs.backfill(context)
            let catalog = ExerciseCatalog()
            catalog.reloadCustom(from: context)
            BodyWeight.migrateSetting(context)
            return .ready(Services(container: container, catalog: catalog,
                                   session: WorkoutSession(context: context, catalog: catalog)))
        }
    }
}

@main
struct LiftApp: App {
    @State private var state = AppServices.state
    @AppStorage(AppearanceMode.key) private var appearance: AppearanceMode = AppearanceMode.defaultValue

    init() {
        Appearance.apply()
        DataRevision.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                switch state {
                case .ready(let services):
                    RootView()
                        .environment(services.catalog)
                        .environment(services.session)
                        .environment(DataRevision.shared)
                        .modelContainer(services.container)
                case .failed(let failure):
                    DatabaseRecoveryView(failure: failure) { state = $0 }
                }
            }
            .tint(Theme.chalk)
            .preferredColorScheme(appearance.scheme)
        }
    }
}
