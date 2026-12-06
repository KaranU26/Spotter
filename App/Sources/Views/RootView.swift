import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(WorkoutSession.self) private var session
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var tab: AppTab = .workout

    enum AppTab: Hashable { case workout, history, exercises, profile }

    var body: some View {
        @Bindable var session = session
        let _ = updateTypeScale()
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
        // Fonts are sized when views are built (see TypeScale), so rebuild them when the text size changes.
        // The tab, the workout in progress and everything saved survive; navigation stacks start over.
        .id(dynamicTypeSize)
        .tabViewBottomAccessory(isEnabled: session.isActive) {
            ActiveWorkoutBar()
        }
        .onChange(of: tab) { Haptics.select() }
        .overlayHost()
        .fullScreenCover(isPresented: $session.isExpanded) {
            ActiveWorkoutView().overlayHost().id(dynamicTypeSize)
        }
        .sheet(item: $session.justFinished) { workout in
            WorkoutSummaryView(workout: workout).overlayHost().id(dynamicTypeSize)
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

    private func updateTypeScale() {
        let category = UIContentSizeCategory(dynamicTypeSize)
        guard category != TypeScale.category else { return }
        TypeScale.category = category
        Appearance.apply()
    }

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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(WorkoutSession.self) private var session

    var body: some View {
        Button {
            session.isExpanded = true
        } label: {
            HStack(spacing: 12) {
                LiveDot()
                VStack(alignment: .leading, spacing: 0) {
                    Text(session.workout?.name ?? "Workout")
                        .font(.system(size: TypeScale.size(15), weight: .bold, design: .default).width(.expanded))
                        .foregroundStyle(Theme.chalk)
                        .lineLimit(1)
                    if let start = session.workout?.startedAt {
                        Text(start, style: .timer)
                            .font(.system(size: TypeScale.size(13), weight: .medium).monospacedDigit())
                            .foregroundStyle(Theme.ash)
                    }
                }
                Spacer()
                if let end = session.restEnd {
                    HStack(spacing: 5) {
                        Image(systemName: "timer")
                        Text(timerInterval: end.countdownRange(), countsDown: true)
                            .monospacedDigit()
                    }
                    .font(.system(size: TypeScale.size(14), weight: .bold))
                    .foregroundStyle(Theme.signalText)
                    .transition(Motion.transition(.opacity.combined(with: .scale(scale: 0.9)), reduceMotion: reduceMotion))
                }
                Image(systemName: "chevron.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.ash)
            }
            .animation(Motion.response(reduceMotion), value: session.restEnd == nil)
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
