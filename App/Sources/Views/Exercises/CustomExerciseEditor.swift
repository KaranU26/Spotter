import SwiftData
import SwiftUI

/// Create or edit a user-made exercise. It can borrow the animation of any built-in exercise.
struct CustomExerciseEditor: View {
    /// Nil to create a new one.
    let existing: CustomExercise?
    var onSave: ((ExerciseInfo) -> Void)?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(ExerciseCatalog.self) private var catalog

    @State private var name = ""
    @State private var equipment = "barbell"
    @State private var muscle = "chest"
    @State private var secondary: Set<String> = []
    @State private var tracking: Tracking = .weightReps
    @State private var animationID: String?
    @State private var notes = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Exercise name", text: $name).font(.headline)
                }
                Section {
                    Picker("Equipment", selection: $equipment) {
                        ForEach(Muscles.equipment, id: \.self) { Text(Muscles.equipmentName($0)).tag($0) }
                    }
                    Picker("Primary muscle", selection: $muscle) {
                        ForEach(Muscles.all, id: \.self) { Text(Muscles.name($0)).tag($0) }
                    }
                    NavigationLink {
                        MultiMusclePicker(selection: $secondary, excluding: muscle)
                    } label: {
                        LabeledContent("Other muscles", value: secondary.isEmpty ? "None" : secondary.sorted().map(Muscles.name).joined(separator: ", "))
                    }
                    Picker("Logged as", selection: $tracking) {
                        ForEach(Tracking.allCases) { Text($0.label).tag($0) }
                    }
                }
                Section {
                    NavigationLink {
                        AnimationChooser(selection: $animationID)
                    } label: {
                        HStack(spacing: 12) {
                            ExerciseThumbnail(info: animationID.flatMap { catalog[$0] }, size: 44)
                            VStack(alignment: .leading) {
                                Text("Animation")
                                Text(animationID.map { catalog.name($0) } ?? "None")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } footer: {
                    Text("Show the 3D animation of a similar built-in exercise.")
                }
                Section("How to") {
                    TextField("One step per line", text: $notes, axis: .vertical)
                        .lineLimit(3...8)
                }
            }
            .navigationTitle(existing == nil ? "New Exercise" : "Edit Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .bold()
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let existing else { return }
        name = existing.name
        equipment = existing.equipment
        muscle = existing.muscle
        secondary = Set(existing.secondary)
        tracking = existing.tracking
        animationID = existing.animationID
        notes = existing.notes
    }

    private func save() {
        let exercise = existing ?? CustomExercise(name: name, equipment: equipment, muscle: muscle, tracking: tracking, animationID: animationID)
        exercise.name = name.trimmingCharacters(in: .whitespaces)
        exercise.equipment = equipment
        exercise.muscle = muscle
        exercise.secondary = secondary.filter { $0 != muscle }.sorted()
        exercise.tracking = tracking
        exercise.animationID = animationID
        exercise.notes = notes
        if existing == nil { context.insert(exercise) }
        context.saveOrLog()
        catalog.reloadCustom(from: context)
        if let info = catalog[exercise.id] { onSave?(info) }
        dismiss()
    }
}

struct MultiMusclePicker: View {
    @Binding var selection: Set<String>
    let excluding: String

    var body: some View {
        List(Muscles.all.filter { $0 != excluding }, id: \.self) { muscle in
            Button {
                if selection.contains(muscle) { selection.remove(muscle) } else { selection.insert(muscle) }
            } label: {
                HStack {
                    Text(Muscles.name(muscle)).foregroundStyle(.primary)
                    Spacer()
                    if selection.contains(muscle) { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                }
            }
        }
        .navigationTitle("Other Muscles")
    }
}

/// Pick a built-in exercise whose animation to borrow.
struct AnimationChooser: View {
    @Binding var selection: String?

    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        // One entry per animation: skip variants that reuse another exercise's file.
        let list = catalog.builtIn
            .filter { $0.file == "\($0.id).stk" }
            .filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
        List {
            Button {
                selection = nil
                dismiss()
            } label: {
                HStack {
                    Text("No animation").foregroundStyle(.primary)
                    Spacer()
                    if selection == nil { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                }
            }
            ForEach(list) { info in
                Button {
                    selection = info.id
                    dismiss()
                } label: {
                    HStack {
                        ExerciseRow(info: info)
                        if selection == info.id { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .searchable(text: $search)
        .navigationTitle("Animation")
    }
}
