import SwiftUI

/// Search + filter state shared by the library and the picker.
struct ExerciseFilter {
    var search = ""
    var equipment: String?
    var muscle: String?
    var group: MuscleGroup?

    func apply(_ list: [ExerciseInfo]) -> [ExerciseInfo] {
        // "pull up", "pullup" and "Pull-Up" all match: compare letters and digits only.
        func squash(_ text: String) -> String {
            text.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        let query = squash(search)
        return list.filter { info in
            (equipment == nil || info.equipment == equipment)
                && (group == nil || info.group == group)
                && (muscle == nil || info.muscle == muscle || info.secondary.contains(muscle!))
                && (query.isEmpty || squash(info.name).contains(query)
                    || squash(info.muscleName).contains(query)
                    || squash(info.equipmentName).contains(query))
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

/// Body-part chips plus an equipment menu.
struct FilterBar: View {
    @Binding var filter: ExerciseFilter
    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                FilterMenu(title: "Equipment", options: catalog.equipmentOptions, label: Muscles.equipmentName, selection: $filter.equipment)
                Rectangle().fill(Theme.rule).frame(width: 1, height: 22)
                Chip(title: "All", selected: filter.group == nil) { set(nil) }
                ForEach(MuscleGroup.allCases) { group in
                    Chip(title: group.title, selected: filter.group == group) { set(group) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
    }

    private func set(_ group: MuscleGroup?) {
        withAnimation(Motion.response(reduceMotion)) { filter.group = group }
    }
}

/// Every exercise as a figure on a tile; each opens with a zoom into its detail.
struct ExerciseLibraryView: View {
    @Environment(ExerciseCatalog.self) private var catalog
    @State private var filter = ExerciseFilter()
    @State private var width: CGFloat = 0
    @State private var creating = false
    @Namespace private var zoom

    var body: some View {
        let sections = filter.sections(catalog.exercises)
        let tile = max(floor((width - 32 - 12) / 2), 0)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
                SearchField(prompt: "Search \(catalog.exercises.count) exercises", text: $filter.search)
                    .padding(.bottom, 10)
                FilterBar(filter: $filter)
                    .padding(.horizontal, -16)
                    .padding(.bottom, 8)
                if tile > 0 {
                    ForEach(sections, id: \.0) { group, exercises in
                        SectionHeading(title: group.title) {
                            Text("\(exercises.count)")
                                .font(.system(size: TypeScale.size(14), weight: .medium).monospacedDigit())
                                .foregroundStyle(Theme.ash)
                        }
                        .padding(.top, 20)
                        .padding(.bottom, 12)
                        LazyVGrid(columns: [GridItem(.fixed(tile), spacing: 12), GridItem(.fixed(tile))], alignment: .leading, spacing: 18) {
                            ForEach(exercises) { info in
                                NavigationLink(value: info) {
                                    ExerciseTile(info: info, size: tile)
                                        .matchedTransitionSource(id: info.id, in: zoom)
                                }
                                .buttonStyle(.pressable)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.immediately)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(Theme.ink)
        .overlay {
            if sections.isEmpty {
                ContentUnavailableView.search(text: filter.search)
            }
        }
        .navigationTitle("Exercises")
        .navigationDestination(for: ExerciseInfo.self) { info in
            ExerciseDetailView(info: info)
                .navigationTransition(.zoom(sourceID: info.id, in: zoom))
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
            CustomExerciseEditor(existing: nil).overlayHost()
        }
    }
}

/// A square stage still of the exercise with its name and muscle underneath.
struct ExerciseTile: View {
    let info: ExerciseInfo
    let size: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ExerciseThumbnail(info: info, size: size, cornerRadius: Theme.Radius.card)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.name)
                    .font(.system(size: TypeScale.size(15), weight: .semibold))
                    .foregroundStyle(Theme.chalk)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(info.isCustom ? "Custom, \(info.equipmentName.lowercased())" : info.equipmentName)
                    .font(.system(size: TypeScale.size(13)))
                    .foregroundStyle(Theme.ash)
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .frame(width: size, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Multi-select sheet for adding exercises to a workout or routine. When replacing one,
/// exercises for the same muscle come first.
struct ExercisePickerView: View {
    var title = "Add Exercises"
    var allowsMultiple = true
    /// The exercise being replaced, if any.
    var similarTo: String?
    let onPick: ([ExerciseInfo]) -> Void

    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var filter = ExerciseFilter()
    @State private var selected: [String] = []
    @State private var preview: ExerciseInfo?
    @State private var creating = false

    var body: some View {
        NavigationStack {
            let sections = filter.sections(catalog.exercises)
            let similar = similarExercises
            List {
                Section {
                    VStack(spacing: 10) {
                        SearchField(prompt: "Search \(catalog.exercises.count) exercises", text: $filter.search)
                            .padding(.horizontal, 16)
                        FilterBar(filter: $filter)
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    Button {
                        creating = true
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "plus")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(Theme.chalk)
                                .frame(width: 48, height: 48)
                                .background(Theme.steel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Create custom exercise").font(.system(size: TypeScale.size(16), weight: .semibold)).foregroundStyle(Theme.chalk)
                                Text("Pick an animation and what it works").font(.system(size: TypeScale.size(14))).foregroundStyle(Theme.ash)
                            }
                        }
                    }
                    .buttonStyle(.pressable)
                    .listRowBackground(Theme.iron)
                }
                if !similar.isEmpty {
                    Section {
                        ForEach(similar) { row($0) }
                    } header: {
                        sectionHeader("Similar to \(catalog.name(similarTo ?? ""))")
                    }
                }
                ForEach(sections, id: \.0) { group, exercises in
                    Section {
                        ForEach(exercises) { info in
                            row(info)
                        }
                    } header: {
                        sectionHeader(group.title)
                    }
                }
            }
            .inkList()
            .overlay {
                if sections.isEmpty {
                    ContentUnavailableView.search(text: filter.search)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if allowsMultiple, !chosen.isEmpty {
                    Button("Add \(chosen.count) exercise\(chosen.count == 1 ? "" : "s")") {
                        onPick(chosen)
                        dismiss()
                    }
                    .buttonStyle(.primaryLarge)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(Motion.snappy, value: chosen.isEmpty)
            .sheet(isPresented: $creating) {
                CustomExerciseEditor(existing: nil) { info in
                    if allowsMultiple {
                        selected.append(info.id)
                    } else {
                        onPick([info])
                        dismiss()
                    }
                }
                .overlayHost()
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(item: $preview) { info in
                NavigationStack {
                    ExerciseDetailView(info: info, showsStart: false)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { preview = nil } }
                        }
                }
                .overlayHost()
            }
        }
    }

    /// Same primary muscle, same equipment first.
    private var similarExercises: [ExerciseInfo] {
        guard let id = similarTo, let base = catalog[id], filter.search.isEmpty, filter.group == nil, filter.equipment == nil else { return [] }
        return catalog.exercises
            .filter { $0.id != id && $0.muscle == base.muscle }
            .sorted { ($0.equipment == base.equipment ? 0 : 1, $0.name) < ($1.equipment == base.equipment ? 0 : 1, $1.name) }
            .prefix(8)
            .map { $0 }
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.display(17, .bold))
            .foregroundStyle(Theme.chalk)
            .textCase(nil)
            .padding(.leading, -16)
    }

    /// Selected exercises that still resolve to an active catalog entry (one archived meanwhile drops out).
    private var chosen: [ExerciseInfo] {
        var seen: Set<String> = []
        return selected.filter { seen.insert($0).inserted }.compactMap { catalog[$0] }.filter { !$0.isArchived }
    }

    private func row(_ info: ExerciseInfo) -> some View {
        let index = chosen.firstIndex { $0.id == info.id }
        return HStack {
            Button {
                if !allowsMultiple {
                    onPick([info])
                    dismiss()
                } else if index != nil {
                    selected.removeAll { $0 == info.id }
                } else {
                    selected.append(info.id)
                }
            } label: {
                ExerciseRow(info: info)
            }
            .buttonStyle(.plain)
            Button {
                preview = info
            } label: {
                Image(systemName: "info.circle").foregroundStyle(Theme.ash)
            }
            .buttonStyle(.plain)
            if allowsMultiple {
                ZStack {
                    Circle().strokeBorder(index == nil ? Theme.ash.opacity(0.6) : Theme.chalk, lineWidth: 2)
                    if let index {
                        Circle().fill(Theme.chalk)
                        Text("\(index + 1)").font(.system(size: TypeScale.size(12), weight: .heavy)).foregroundStyle(Theme.ink)
                    }
                }
                .animation(Motion.snappy, value: index)
                .frame(width: 24, height: 24)
                .padding(.leading, 6)
            }
        }
        .listRowBackground(index == nil ? Theme.iron : Theme.chalk.opacity(0.1))
    }
}
