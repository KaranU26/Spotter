import SwiftData
import SwiftUI

/// Fix a finished workout: name, notes, date and length, and every exercise and set.
/// Changes stay unsaved (autosave paused) until Save; Cancel rolls them back.
struct EditWorkoutView: View {
    let workout: Workout

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var editor: WorkoutEditor?
    @State private var minutes: Double?
    @State private var confirmCancel = false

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
                    .font(.title3.bold())
                DatePicker("Started", selection: $workout.startedAt)
                HStack {
                    Text("Duration")
                    Spacer()
                    NumberField(value: $minutes, placeholder: "0", decimals: false)
                        .frame(width: 80)
                    Text("min").foregroundStyle(.secondary)
                }
                TextField("Notes", text: $workout.notes, axis: .vertical)
            } footer: {
                Text("Unticked sets are removed when you save.")
            }
        } footer: {
            EmptyView()
        }
        .navigationTitle("Edit Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    if context.hasChanges { confirmCancel = true } else { dismiss() }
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
        .alert("Discard your changes?", isPresented: $confirmCancel) {
            Button("Keep Editing", role: .cancel) {}
            Button("Discard Changes", role: .destructive) {
                context.rollback()
                dismiss()
            }
        }
    }
}
