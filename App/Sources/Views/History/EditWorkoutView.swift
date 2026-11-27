import SwiftData
import SwiftUI
import UIKit

/// Fix a finished workout: name, notes, date and length, and every exercise and set.
/// Changes stay unsaved (autosave paused) until Save; Cancel rolls them back.
struct EditWorkoutView: View {
    let workout: Workout

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var editor: WorkoutEditor?
    @State private var minutes: Double?
    @Environment(\.overlay) private var overlay
    @State private var keypad = KeypadController()

    var body: some View {
        NavigationStack {
            if let editor {
                content(editor)
            }
        }
        .interactiveDismissDisabled()
        .onAppear {
            guard editor == nil else { return }
            context.saveOrLog()
            context.autosaveEnabled = false
            editor = WorkoutEditor(workout: workout, context: context, isLive: false)
            minutes = (workout.duration / 60).rounded()
        }
        .onDisappear { context.autosaveEnabled = true }
    }

    private func content(_ editor: WorkoutEditor) -> some View {
        @Bindable var workout = workout
        return WorkoutLogList(editor: editor, onToggle: { set, entry, previous in
            editor.toggle(set, in: entry, previous: previous)
        }) {
            Section {
                TextField("Workout name", text: $workout.name)
                    .font(.display(22, .heavy))
                    .foregroundStyle(Theme.chalk)
                    .padding(.vertical, 6)
                DateRow(title: "Started", date: $workout.startedAt, includesTime: true)
                    .listRowInsets(EdgeInsets())
                HStack {
                    Text("Duration").font(.system(size: TypeScale.size(16), weight: .medium)).foregroundStyle(Theme.chalk)
                    Spacer()
                    NumberField(value: $minutes, placeholder: "0", decimals: false)
                        .frame(width: 80)
                    Text("min").foregroundStyle(Theme.ash)
                }
                TextField("Notes", text: $workout.notes, axis: .vertical)
                    .foregroundStyle(Theme.chalk)
            } footer: {
                Text("Unticked sets are removed when you save.").foregroundStyle(Theme.ash)
            }
        } footer: {
            EmptyView()
        }
        .environment(\.keypad, keypad)
        .safeAreaInset(edge: .bottom) {
            KeypadPanel(controller: keypad)
                .transition(.move(edge: .bottom))
                .animation(Motion.snappy, value: keypad.active == nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keypad.close()
        }
        .navigationTitle("Edit Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    guard context.hasChanges else { return dismiss() }
                    overlay.confirm("Discard your changes?", message: "The workout goes back to how it was.",
                                    confirm: "Discard changes", destructive: true, cancel: "Keep editing") {
                        context.rollback()
                        dismiss()
                    }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    dismissKeyboard()
                    editor.removeUnfinished()
                    workout.endedAt = workout.startedAt.addingTimeInterval(max(minutes ?? 1, 1) * 60)
                    context.saveOrLog()
                    let workout = self.workout, context = self.context
                    Task {
                        await HealthSync.shared.resave(workout)
                        context.saveOrLog()
                    }
                    dismiss()
                }
                .bold()
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { dismissKeyboard() }
            }
        }
    }
}
