import SwiftData
import SwiftUI
import UIKit

/// The full-screen logger for the workout in progress.
struct ActiveWorkoutView: View {
    @Environment(WorkoutSession.self) private var session
    @Environment(ExerciseCatalog.self) private var catalog
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @AppStorage("bodyweight") private var bodyweight = 0.0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.overlay) private var overlay
    @State private var showFinish = false
    @State private var keypad = KeypadController()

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
        }, parentCovers: showFinish) {
            Section {
                VStack(alignment: .leading, spacing: 18) {
                    TextField("Workout name", text: $workout.name)
                        .font(.display(28, .heavy))
                        .foregroundStyle(Theme.chalk)
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(workout.startedAt, style: .timer)
                                .font(.number(22, .bold))
                                .foregroundStyle(Theme.signalText)
                            Text("Duration").font(.system(size: TypeScale.size(13), weight: .medium)).foregroundStyle(Theme.ash)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        StatTile(title: "Volume", value: unit.formatTotal(workout.volume(catalog, bodyweight: bodyweight)), size: 22)
                        StatTile(title: "Sets", value: "\(workout.completedSets.count)", size: 22)
                    }
                    .animation(Motion.snappy, value: workout.completedSets.count)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 8, trailing: 4))
                .listRowBackground(Color.clear)
            }
        } footer: {
            Button(role: .destructive) {
                confirmDiscard()
            } label: {
                Text("Discard workout")
                    .font(.system(size: TypeScale.size(15), weight: .semibold))
                    .foregroundStyle(Theme.Plate.red)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.pressable)
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
            .listRowBackground(Color.clear)
        }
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
                Button {
                    dismissKeyboard()
                    keypad.close()
                    if session.hasCompletedSets {
                        showFinish = true
                    } else {
                        overlay.confirm("No completed sets", message: "Tick off at least one set to save this workout.",
                                        confirm: "Discard workout", destructive: true, cancel: "Keep logging") { session.discard() }
                    }
                } label: {
                    Text("Finish").font(.system(size: TypeScale.size(16), weight: .bold)).foregroundStyle(Theme.ink)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.chalk)
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { dismissKeyboard() }
            }
        }
        .environment(\.keypad, keypad)
        .safeAreaInset(edge: .bottom) {
            ZStack {
                if keypad.active != nil {
                    KeypadPanel(controller: keypad, restEnd: session.restEnd)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                } else if session.restEnd != nil {
                    RestTimerBar()
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(Motion.response(reduceMotion), value: session.restEnd == nil)
            .animation(Motion.response(reduceMotion), value: keypad.active == nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keypad.close()
        }
        .sheet(isPresented: $showFinish) {
            FinishWorkoutView(workout: workout).overlayHost()
        }
    }

    private func confirmDiscard() {
        overlay.confirm("Discard this workout?", message: "Everything logged in this workout will be deleted.",
                        confirm: "Discard workout", destructive: true) { session.discard() }
    }
}
