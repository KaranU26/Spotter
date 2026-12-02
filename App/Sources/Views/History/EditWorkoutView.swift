import SwiftData
import SwiftUI
import UIKit

/// Fix a finished workout: name, notes, date and length, and every exercise and set.
/// Edits happen in a private copy (`WorkoutEditSession`); nothing is saved until Save, and Cancel discards them.
struct EditWorkoutView: View {
    let workout: Workout
    /// A message for the screen underneath, when the editor closes because of an error (this sheet's own overlay goes
    /// away with it).
    struct ExitMessage: Equatable {
        let text: String
        let icon: String
    }
    var onExit: (ExitMessage) -> Void = { _ in }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var session: WorkoutEditSession?
    @State private var minutes: Double?
    @State private var initialMinutes: Double?
    @Environment(\.overlay) private var overlay
    @State private var keypad = KeypadController()

    var body: some View {
        NavigationStack {
            if let session {
                content(session)
            }
        }
        .interactiveDismissDisabled()
        .onAppear {
            guard session == nil else { return }
            do {
                try context.save()
            } catch {
                onExit(ExitMessage(text: "Couldn't open this workout. Try again.", icon: "exclamationmark.triangle"))
                dismiss()
                return
            }
            guard let made = WorkoutEditSession(editing: workout, container: context.container) else { dismiss(); return }
            session = made
            minutes = (made.workout.duration / 60).rounded()
            initialMinutes = minutes
        }
    }

    private func content(_ session: WorkoutEditSession) -> some View {
        @Bindable var workout = session.workout
        return WorkoutLogList(editor: session.editor, onToggle: { set, entry, previous in
            session.editor.toggle(set, in: entry, previous: previous)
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
                    guard session.hasChanges || minutes != initialMinutes else { return dismiss() }
                    overlay.confirm("Discard your changes?", message: "The workout goes back to how it was.",
                                    confirm: "Discard changes", destructive: true, cancel: "Keep editing") {
                        session.discard()
                        dismiss()
                    }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    dismissKeyboard()
                    do {
                        try session.save(durationMinutes: minutes)
                    } catch WorkoutEditSession.EditError.workoutGone {
                        onExit(ExitMessage(text: "This workout was deleted.", icon: "trash"))
                        dismiss()
                        return
                    } catch {
                        overlay.toast("Couldn't save your changes. Try again.", icon: "exclamationmark.triangle")
                        return
                    }
                    Task { await session.resaveToHealth() }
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
