import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(WorkoutSession.self) private var session
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .workout

    enum AppTab: Hashable { case workout, history, exercises, profile }

    var body: some View {
        @Bindable var session = session
        TabView(selection: $tab) {
            Tab("Workout", systemImage: "dumbbell.fill", value: .workout) {
                NavigationStack { WorkoutHomeView() }
            }
            Tab("History", systemImage: "clock.arrow.circlepath", value: .history) {
                NavigationStack { HistoryView() }
            }
            Tab("Exercises", systemImage: "figure.strengthtraining.traditional", value: .exercises) {
                NavigationStack { ExerciseLibraryView() }
            }
            Tab("Profile", systemImage: "person.crop.circle", value: .profile) {
                NavigationStack { ProfileView() }
            }
        }
        .tabViewBottomAccessory(isEnabled: session.isActive) {
            ActiveWorkoutBar()
        }
        .fullScreenCover(isPresented: $session.isExpanded) {
            ActiveWorkoutView()
        }
        .sheet(item: $session.justFinished) { workout in
            WorkoutSummaryView(workout: workout)
        }
        // Typed-in weights and notes only autosave every so often; don't lose them if iOS
        // kills the app in the background.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, context.autosaveEnabled { context.saveOrLog() }
            if phase == .background { WidgetSync.update(context: context, catalog: catalog, session: session) }
            if phase == .active { Task { await HealthSync.shared.importBodyWeights(context: context) } }
        }
        .onChange(of: session.isActive) {
            WidgetSync.update(context: context, catalog: catalog, session: session)
        }
        .task {
            WidgetSync.update(context: context, catalog: catalog, session: session)
        }
        .onOpenURL(perform: handle)
    }

    @Environment(ExerciseCatalog.self) private var catalog

    /// lift://open, lift://start, lift://start?routine=<uuid> (from widgets).
    private func handle(_ url: URL) {
        guard url.scheme == LiftLink.scheme else { return }
        tab = .workout
        guard url.host == "start", !session.isActive else {
            if session.isActive { session.isExpanded = true }
            return
        }
        let routineID = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "routine" }?.value.flatMap(UUID.init(uuidString:))
        if let routineID, let routine = Routines.find(routineID, in: context) {
            session.start(routine)
        } else {
            session.startEmpty()
        }
    }
}

enum Routines {
    @MainActor
    static func find(_ id: UUID, in context: ModelContext) -> Routine? {
        try? context.fetch(FetchDescriptor<Routine>(predicate: #Predicate { $0.uuid == id })).first
    }
}

/// Collapsed workout in progress, shown above the tab bar. Tap to reopen.
struct ActiveWorkoutBar: View {
    @Environment(WorkoutSession.self) private var session

    var body: some View {
        Button {
            session.isExpanded = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "figure.strengthtraining.traditional")
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.workout?.name ?? "Workout")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let start = session.workout?.startedAt {
                        Text(start, style: .timer)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let end = session.restEnd {
                    Label {
                        Text(timerInterval: Date.now...end, countsDown: true)
                            .monospacedDigit()
                    } icon: {
                        Image(systemName: "timer")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                }
                Image(systemName: "chevron.up")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
