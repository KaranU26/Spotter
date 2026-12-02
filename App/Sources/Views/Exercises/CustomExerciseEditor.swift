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
    @State private var usage: (workouts: Int, routines: Int)?
    @Environment(\.exerciseDetailInsideEditor) private var insideEditor
    @Environment(\.overlay) private var overlay

    /// Once an exercise is in a workout or routine, how it's logged can't change, or its history would be reinterpreted.
    private var trackingLocked: Bool { existing != nil && (insideEditor || Stats.isUsed(usage)) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Exercise name", text: $name)
                        .font(.display(20, .heavy))
                        .foregroundStyle(Theme.chalk)
                        .padding(.vertical, 6)
                }
                Section {
                    ValueRow(title: "Equipment", value: Muscles.equipmentName(equipment)) {
                        overlay.choose("Equipment", options: Muscles.equipment.map { Choice($0, Muscles.equipmentName($0)) },
                                       selected: equipment, layout: .grid(columns: 2)) { equipment = $0 }
                    }
                    .listRowInsets(EdgeInsets())
                    ValueRow(title: "Primary muscle", value: Muscles.name(muscle)) {
                        overlay.choose("Primary muscle", options: Muscles.all.map { Choice($0, Muscles.name($0)) },
                                       selected: muscle, layout: .grid(columns: 2)) { muscle = $0 }
                    }
                    .listRowInsets(EdgeInsets())
                    NavigationLink {
                        MultiMusclePicker(selection: $secondary, excluding: muscle)
                    } label: {
                        LabeledContent("Other muscles", value: secondary.isEmpty ? "None" : secondary.sorted().map(Muscles.name).joined(separator: ", "))
                    }
                    ValueRow(title: "Logged as", value: tracking.label, showsChevron: !trackingLocked) {
                        guard !trackingLocked else { return }
                        overlay.choose("Logged as", subtitle: "Which numbers you enter for each set.",
                                       options: Tracking.allCases.map { Choice($0, $0.label) }, selected: tracking) { tracking = $0 }
                    }
                    .disabled(trackingLocked)
                    .accessibilityHint(trackingLocked ? "Locked because this exercise has history" : "")
                    .listRowInsets(EdgeInsets())
                } footer: {
                    if trackingLocked {
                        if let usage, Stats.isUsed(usage) {
                            Text("Locked because it's used in \(Stats.usageText(usage)). To log it differently, make a new exercise.")
                        } else if insideEditor {
                            Text("Locked while you're editing a workout or routine.")
                        } else {
                            Text("Locked because its history couldn't be checked. Try again later.")
                        }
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
            .inkList()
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
        usage = Stats.usage(of: existing.id, in: context)
    }

    private func save() {
        let exercise = existing ?? CustomExercise(name: name, equipment: equipment, muscle: muscle, tracking: tracking, animationID: animationID)
        exercise.name = name.trimmingCharacters(in: .whitespaces)
        exercise.equipment = equipment
        exercise.muscle = muscle
        exercise.secondary = secondary.filter { $0 != muscle }.sorted()
        // The UI can't change it while locked; guard anyway so history is never reinterpreted.
        // Re-checked now: the count from load() can be stale, and a failed check counts as used.
        if existing == nil || (!insideEditor && !Stats.isUsed(Stats.usage(of: exercise.id, in: context))) { exercise.tracking = tracking }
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
        .inkList()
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
        .safeAreaInset(edge: .top) {
            SearchField(prompt: "Search animations", text: $search)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Theme.ink)
        }
        .inkList()
        .inkList()
        .navigationTitle("Animation")
    }
}
