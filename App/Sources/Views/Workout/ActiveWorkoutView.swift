import SwiftData
import SwiftUI

/// The full-screen logger for the workout in progress.
struct ActiveWorkoutView: View {
    @Environment(WorkoutSession.self) private var session
    @Environment(ExerciseCatalog.self) private var catalog
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @AppStorage("bodyweight") private var bodyweight = 0.0

    @State private var confirmDiscard = false
    @State private var showFinish = false
    @State private var noSetsAlert = false

    var body: some View {
        NavigationStack {
            if let workout = session.workout, let editor = session.editor {
                content(workout, editor: editor)
            } else {
                Color.clear
            }
        }
    }

    private func content(_ workout: Workout, editor: WorkoutEditor) -> some View {
        @Bindable var workout = workout
        return WorkoutLogList(editor: editor, onToggle: { set, entry, previous in
            session.toggle(set, in: entry, previous: previous)
        }) {
            Section {
                TextField("Workout name", text: $workout.name)
                    .font(.title3.bold())
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Duration").font(.caption).foregroundStyle(.secondary)
                        Text(workout.startedAt, style: .timer).font(.headline.monospacedDigit()).foregroundStyle(Theme.accent)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    StatTile(title: "Volume", value: unit.formatTotal(workout.volume(catalog, bodyweight: bodyweight)))
                    StatTile(title: "Sets", value: "\(workout.completedSets.count)")
                }
            }
        } footer: {
            Button(role: .destructive) {
                confirmDiscard = true
            } label: {
                Text("Discard Workout").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
            .listRowBackground(Color.clear)
        }
        .navigationTitle("Log Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    session.isExpanded = false
                } label: {
                    Image(systemName: "chevron.down")
                }
                .accessibilityLabel("Minimise")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Finish") {
                    dismissKeyboard()
                    if session.hasCompletedSets { showFinish = true } else { noSetsAlert = true }
                }
                .buttonStyle(.borderedProminent)
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { dismissKeyboard() }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if session.restEnd != nil { RestTimerBar() }
        }
        .sheet(isPresented: $showFinish) {
            FinishWorkoutView(workout: workout)
        }
        .alert("Discard this workout?", isPresented: $confirmDiscard) {
            Button("Cancel", role: .cancel) {}
            Button("Discard Workout", role: .destructive) { session.discard() }
        } message: {
            Text("Everything logged in this workout will be deleted.")
        }
        .alert("No completed sets", isPresented: $noSetsAlert) {
            Button("Keep Logging", role: .cancel) {}
            Button("Discard Workout", role: .destructive) { session.discard() }
        } message: {
            Text("Tick off at least one set to save this workout.")
        }
    }
}
