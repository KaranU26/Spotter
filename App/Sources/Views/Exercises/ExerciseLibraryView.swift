import SwiftUI

/// Search + filter state shared by the library and the picker.
struct ExerciseFilter {
    var search = ""
    var equipment: String?
    var muscle: String?

    func apply(_ list: [ExerciseInfo]) -> [ExerciseInfo] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return list.filter { info in
            (equipment == nil || info.equipment == equipment)
                && (muscle == nil || info.muscle == muscle || info.secondary.contains(muscle!))
                && (query.isEmpty || info.name.localizedCaseInsensitiveContains(query)
                    || info.muscleName.localizedCaseInsensitiveContains(query)
                    || info.equipmentName.localizedCaseInsensitiveContains(query))
        }
    }

    /// Body-part sections in a fixed order, alphabetical inside.
    func sections(_ list: [ExerciseInfo]) -> [(MuscleGroup, [ExerciseInfo])] {
        let grouped = Dictionary(grouping: apply(list), by: \.group)
        return MuscleGroup.allCases.compactMap { group in
            grouped[group].map { (group, $0) }
        }
    }
}

struct FilterBar: View {
    @Binding var filter: ExerciseFilter
    @Environment(ExerciseCatalog.self) private var catalog

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                FilterMenu(title: "Equipment", options: catalog.equipmentOptions, label: Muscles.equipmentName, selection: $filter.equipment)
                FilterMenu(title: "Muscle", options: catalog.muscleOptions, label: Muscles.name, selection: $filter.muscle)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
    }
}

struct ExerciseLibraryView: View {
    @Environment(ExerciseCatalog.self) private var catalog
    @State private var filter = ExerciseFilter()

    var body: some View {
        let sections = filter.sections(catalog.exercises)
        List {
            Section {
                FilterBar(filter: $filter)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            ForEach(sections, id: \.0) { group, exercises in
                Section(group.title) {
                    ForEach(exercises) { info in
                        NavigationLink(value: info) {
                            ExerciseRow(info: info)
                        }
                    }
                }
            }
        }
        .overlay {
            if sections.isEmpty {
                ContentUnavailableView.search(text: filter.search)
            }
        }
        .navigationTitle("Exercises")
        .searchable(text: $filter.search, prompt: "Search \(catalog.exercises.count) exercises")
        .navigationDestination(for: ExerciseInfo.self) { info in
            ExerciseDetailView(info: info)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    creating = true
                } label: {
                    Label("New Exercise", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $creating) {
            CustomExerciseEditor(existing: nil)
        }
    }

    @State private var creating = false
}

/// Multi-select sheet for adding exercises to a workout or routine.
struct ExercisePickerView: View {
    var title = "Add Exercises"
    var allowsMultiple = true
    let onPick: ([ExerciseInfo]) -> Void

    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss
    @State private var filter = ExerciseFilter()
    @State private var selected: [ExerciseInfo] = []
    @State private var preview: ExerciseInfo?
    @State private var creating = false

    var body: some View {
        NavigationStack {
            let sections = filter.sections(catalog.exercises)
            List {
                Section {
                    FilterBar(filter: $filter)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    Button {
                        creating = true
                    } label: {
                        Label("Create Custom Exercise", systemImage: "plus.circle")
                    }
                }
                ForEach(sections, id: \.0) { group, exercises in
                    Section(group.title) {
                        ForEach(exercises) { info in
                            row(info)
                        }
                    }
                }
            }
            .sheet(isPresented: $creating) {
                CustomExerciseEditor(existing: nil) { info in
                    if allowsMultiple {
                        selected.append(info)
                    } else {
                        onPick([info])
                        dismiss()
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $filter.search, placement: .navigationBarDrawer(displayMode: .always))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                if allowsMultiple {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(selected.isEmpty ? "Add" : "Add \(selected.count)") {
                            onPick(selected)
                            dismiss()
                        }
                        .disabled(selected.isEmpty)
                    }
                }
            }
            .sheet(item: $preview) { info in
                NavigationStack {
                    ExerciseDetailView(info: info)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { preview = nil } }
                        }
                }
            }
        }
    }

    private func row(_ info: ExerciseInfo) -> some View {
        let index = selected.firstIndex(of: info)
        return HStack {
            Button {
                if !allowsMultiple {
                    onPick([info])
                    dismiss()
                } else if let index {
                    selected.remove(at: index)
                } else {
                    selected.append(info)
                }
            } label: {
                ExerciseRow(info: info)
            }
            .buttonStyle(.plain)
            Button {
                preview = info
            } label: {
                Image(systemName: "info.circle").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            if allowsMultiple {
                ZStack {
                    Circle().strokeBorder(index == nil ? Color.secondary.opacity(0.5) : Theme.accent, lineWidth: 2)
                    if let index {
                        Circle().fill(Theme.accent)
                        Text("\(index + 1)").font(.caption.bold()).foregroundStyle(.white)
                    }
                }
                .frame(width: 24, height: 24)
                .padding(.leading, 6)
            }
        }
        .listRowBackground(index == nil ? nil : Theme.accent.opacity(0.12))
    }
}
