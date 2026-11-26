import SwiftData
import SwiftUI

/// Folder names, including ones with no routines yet. Stored one per line.
enum RoutineFolders {
    static let key = "routineFolders"
    static let none = "My Routines"

    static func all(stored: String, routines: [Routine]) -> [String] {
        let names = stored.split(separator: "\n").map(String.init) + routines.compactMap(\.folder)
        return Array(Set(names)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}

/// Workout tab: quick start and routines, grouped in folders.
struct WorkoutHomeView: View {
    @Environment(WorkoutSession.self) private var session
    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.modelContext) private var context
    @Query(sort: [SortDescriptor(\Routine.order), SortDescriptor(\Routine.createdAt)]) private var routines: [Routine]
    @AppStorage(RoutineFolders.key) private var storedFolders = ""

    @State private var editing: Routine?
    @State private var creating = false
    @State private var confirmReplace: Routine?
    @State private var deleting: Routine?
    @State private var folderPrompt: FolderPrompt?
    @State private var folderName = ""

    /// New folder (nil original) or rename.
    struct FolderPrompt: Identifiable {
        var original: String?
        var id: String { original ?? "" }
    }

    var body: some View {
        let folders = RoutineFolders.all(stored: storedFolders, routines: routines)
        List {
            Section {
                Button {
                    if session.isActive { session.isExpanded = true } else { session.startEmpty() }
                } label: {
                    Label(session.isActive ? "Resume Workout" : "Start Empty Workout",
                          systemImage: session.isActive ? "play.fill" : "plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            folderSection(nil, folders: folders)
            ForEach(folders, id: \.self) { folder in
                folderSection(folder, folders: folders)
            }
        }
        .navigationTitle("Workout")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("New Routine", systemImage: "list.bullet.rectangle") { creating = true }
                    Button("New Folder", systemImage: "folder.badge.plus") {
                        folderName = ""
                        folderPrompt = FolderPrompt(original: nil)
                    }
                } label: {
                    Label("New", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $creating) {
            RoutineEditorView(routine: nil)
        }
        .sheet(item: $editing) { routine in
            RoutineEditorView(routine: routine)
        }
        .alert(folderPrompt?.original == nil ? "New Folder" : "Rename Folder",
               isPresented: Binding(get: { folderPrompt != nil }, set: { if !$0 { folderPrompt = nil } })) {
            TextField("Folder name", text: $folderName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { saveFolder() }
        }
        .alert("A workout is already in progress", isPresented: Binding(get: { confirmReplace != nil }, set: { if !$0 { confirmReplace = nil } })) {
            Button("Resume Current", role: .cancel) { session.isExpanded = true }
        } message: {
            Text("Finish or discard it before starting \(confirmReplace?.name ?? "another").")
        }
        .alert("Delete \(deleting?.name ?? "routine")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Delete Routine", role: .destructive) {
                if let deleting { context.delete(deleting) }
                deleting = nil
            }
        } message: {
            Text("Past workouts started from it are kept.")
        }
    }

    @ViewBuilder
    private func folderSection(_ folder: String?, folders: [String]) -> some View {
        let inFolder = routines.filter { $0.folder == folder }
        Section {
            if inFolder.isEmpty {
                if folder == nil && routines.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No routines yet").font(.headline)
                        Text("Save a set of exercises you repeat, like Push, Pull or Legs, and start it in one tap.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("New Routine") { creating = true }.font(.subheadline.weight(.semibold))
                    }
                    .padding(.vertical, 6)
                } else if folder != nil {
                    Text("Empty folder").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            ForEach(inFolder) { routine in
                RoutineCard(routine: routine) {
                    if session.isActive { confirmReplace = routine } else { session.start(routine) }
                }
                .contextMenu {
                    Button("Edit", systemImage: "pencil") { editing = routine }
                    Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(routine) }
                    Menu("Move to Folder", systemImage: "folder") {
                        Button(RoutineFolders.none) { move(routine, to: nil) }
                        ForEach(folders, id: \.self) { name in
                            Button(name) { move(routine, to: name) }
                        }
                    }
                    Button("Delete", systemImage: "trash", role: .destructive) { deleting = routine }
                }
                .swipeActions {
                    Button("Delete", systemImage: "trash", role: .destructive) { deleting = routine }
                    Button("Edit", systemImage: "pencil") { editing = routine }.tint(.gray)
                }
            }
            .onMove { from, to in
                var list = inFolder
                list.move(fromOffsets: from, toOffset: to)
                for (i, r) in list.enumerated() { r.order = i }
            }
        } header: {
            HStack {
                Label(folder ?? RoutineFolders.none, systemImage: folder == nil ? "tray" : "folder")
                Spacer()
                if let folder {
                    Menu {
                        Button("Rename", systemImage: "pencil") {
                            folderName = folder
                            folderPrompt = FolderPrompt(original: folder)
                        }
                        Button("Delete Folder", systemImage: "trash", role: .destructive) { deleteFolder(folder) }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 30, height: 24)
                    }
                }
            }
        }
    }

    private func move(_ routine: Routine, to folder: String?) {
        routine.folder = folder
        routine.order = (routines.filter { $0.folder == folder }.map(\.order).max() ?? -1) + 1
    }

    private func saveFolder() {
        let name = folderName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != RoutineFolders.none else { return }
        var names = storedFolders.split(separator: "\n").map(String.init)
        if let original = folderPrompt?.original {
            names.removeAll { $0 == original }
            for routine in routines where routine.folder == original { routine.folder = name }
        }
        if !names.contains(name) { names.append(name) }
        storedFolders = names.joined(separator: "\n")
    }

    /// Removes the folder; its routines move to My Routines.
    private func deleteFolder(_ folder: String) {
        for routine in routines where routine.folder == folder { move(routine, to: nil) }
        storedFolders = storedFolders.split(separator: "\n").map(String.init).filter { $0 != folder }.joined(separator: "\n")
    }

    private func duplicate(_ routine: Routine) {
        let copy = Routine(name: "\(routine.name) Copy")
        copy.folder = routine.folder
        copy.order = routine.order + 1
        for planned in routine.orderedExercises {
            let e = RoutineExercise(exerciseID: planned.exerciseID, order: planned.order, restSeconds: planned.restSeconds,
                                    supersetGroup: planned.supersetGroup)
            e.sets = planned.orderedSets.map {
                RoutineSet(order: $0.order, kind: $0.kind, weight: $0.weight, reps: $0.reps, seconds: $0.seconds, distance: $0.distance)
            }
            copy.exercises.append(e)
        }
        context.insert(copy)
    }
}

struct RoutineCard: View {
    let routine: Routine
    let onStart: () -> Void
    @Environment(ExerciseCatalog.self) private var catalog

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(routine.name).font(.headline)
                Text(routine.orderedExercises.map { catalog.name($0.exerciseID) }.joined(separator: ", "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            HStack(spacing: 6) {
                ForEach(routine.orderedExercises.prefix(7)) { e in
                    ExerciseThumbnail(info: catalog[e.exerciseID], size: 34)
                }
                if routine.exercises.count > 7 {
                    Text("+\(routine.exercises.count - 7)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            Button(action: onStart) {
                Text("Start Routine")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(Theme.accent)
        }
        .padding(.vertical, 6)
    }
}

/// Create or edit a routine: name, folder, exercises, supersets, target sets, rest.
struct RoutineEditorView: View {
    let routine: Routine?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(ExerciseCatalog.self) private var catalog
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @AppStorage(RoutineFolders.key) private var storedFolders = ""
    @Query private var allRoutines: [Routine]

    @State private var name = ""
    @State private var folder: String?
    @State private var items: [Item] = []
    @State private var showPicker = false
    @State private var reordering = false

    struct Item: Identifiable {
        let id = UUID()
        var exerciseID: String
        var restSeconds: Int
        var superset: Int?
        var sets: [PlannedSet]
    }

    struct PlannedSet: Identifiable {
        let id = UUID()
        var kind: SetKind = .normal
        var weight: Double?
        var reps: Int?
        var seconds: Int?
        var distance: Double?
    }

    var body: some View {
        let letters = Superset.letters(for: items.map(\.superset))
        NavigationStack {
            List {
                Section {
                    TextField("Routine name", text: $name).font(.headline)
                    Picker("Folder", selection: $folder) {
                        Text(RoutineFolders.none).tag(String?.none)
                        ForEach(RoutineFolders.all(stored: storedFolders, routines: allRoutines), id: \.self) {
                            Text($0).tag(String?.some($0))
                        }
                    }
                }
                ForEach($items) { $item in
                    let info = catalog[item.exerciseID]
                    let tracking = info?.tracking ?? .weightReps
                    let letter = item.superset.flatMap { letters[$0] }
                    Section {
                        HStack {
                            ExerciseThumbnail(info: info, size: 40)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(catalog.name(item.exerciseID)).font(.headline)
                                if let letter { SupersetTag(letter: letter) }
                            }
                            Spacer()
                            menu(for: item)
                        }
                        .listRowBackground(SupersetRowBackground(letter: letter))
                        Picker("Rest timer", selection: $item.restSeconds) {
                            ForEach(ExerciseLogSection.restOptions, id: \.self) { s in
                                Text(s == 0 ? "Off" : Durations.clock(s)).tag(s)
                            }
                        }
                        .font(.subheadline)
                        SetHeaderRow(tracking: tracking, unit: unit, planning: true)
                        ForEach($item.sets) { $set in
                            plannedRow($set, number: (item.sets.firstIndex { $0.id == set.id } ?? 0) + 1, tracking: tracking)
                        }
                        .onDelete { item.sets.remove(atOffsets: $0) }
                        .onMove { item.sets.move(fromOffsets: $0, toOffset: $1) }
                        Button {
                            let last = item.sets.last
                            item.sets.append(PlannedSet(weight: last?.weight, reps: last?.reps, seconds: last?.seconds, distance: last?.distance))
                        } label: {
                            Label("Add Set", systemImage: "plus").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.secondary)
                    }
                }
                Section {
                    Button {
                        showPicker = true
                    } label: {
                        Label("Add Exercises", systemImage: "plus").frame(maxWidth: .infinity).font(.headline)
                    }
                    .buttonStyle(.borderedProminent)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }
            .navigationTitle(routine == nil ? "New Routine" : "Edit Routine")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(); dismiss() }
                        .bold()
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || items.isEmpty)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { dismissKeyboard() }
                }
            }
            .sheet(isPresented: $showPicker) {
                ExercisePickerView { picked in
                    let rest = UserDefaults.standard.object(forKey: "defaultRest") as? Int ?? 90
                    items += picked.map { Item(exerciseID: $0.id, restSeconds: rest, sets: [PlannedSet(), PlannedSet(), PlannedSet()]) }
                }
            }
            .sheet(isPresented: $reordering, onDismiss: normalizeSupersets) {
                ReorderItemsView(items: $items)
            }
            .onAppear(perform: load)
        }
    }

    private func menu(for item: Item) -> some View {
        let index = items.firstIndex { $0.id == item.id } ?? 0
        let hasNext = index + 1 < items.count
        return Menu {
            if hasNext {
                Button("Superset With Next", systemImage: "link") { supersetWithNext(index) }
            }
            if item.superset != nil {
                Button("Remove From Superset", systemImage: "link.badge.plus") {
                    items[index].superset = nil
                    normalizeSupersets()
                }
            }
            Button("Reorder Exercises", systemImage: "arrow.up.arrow.down") { reordering = true }
            Button("Remove", systemImage: "trash", role: .destructive) {
                items.removeAll { $0.id == item.id }
                normalizeSupersets()
            }
        } label: {
            Image(systemName: "ellipsis").frame(width: 32, height: 32)
        }
    }

    private func supersetWithNext(_ index: Int) {
        let group = items[index].superset ?? items[index + 1].superset ?? ((items.compactMap(\.superset).max() ?? 0) + 1)
        items[index].superset = group
        items[index + 1].superset = group
        normalizeSupersets()
    }

    /// Supersets must be neighbours with at least two members.
    private func normalizeSupersets() {
        var seen: Set<Int> = []
        var current: Int?
        for i in items.indices {
            guard let group = items[i].superset else { current = nil; continue }
            if group == current { continue }
            if seen.contains(group) { items[i].superset = nil; current = nil; continue }
            seen.insert(group)
            current = group
        }
        for group in seen where items.filter({ $0.superset == group }).count < 2 {
            if let i = items.firstIndex(where: { $0.superset == group }) { items[i].superset = nil }
        }
    }

    private func plannedRow(_ set: Binding<PlannedSet>, number: Int, tracking: Tracking) -> some View {
        HStack(spacing: 6) {
            Menu {
                Picker("Set type", selection: set.kind) {
                    ForEach(SetKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            } label: {
                Text(set.wrappedValue.kind.badge ?? "\(number)")
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(SetText.color(set.wrappedValue.kind))
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            }
            .frame(width: 32)
            Spacer().frame(maxWidth: .infinity)
            switch tracking {
            case .weightReps, .weightedReps, .assistedReps:
                NumberField(value: Binding(get: { set.wrappedValue.weight.map(unit.fromKg) },
                                           set: { set.wrappedValue.weight = $0.map(unit.toKg) }),
                            placeholder: "–", decimals: true)
                    .frame(width: 60)
                NumberField(value: intBinding(set, \.reps), placeholder: "–", decimals: false).frame(width: 50)
            case .reps:
                NumberField(value: intBinding(set, \.reps), placeholder: "–", decimals: false).frame(width: 70)
            case .duration:
                NumberField(value: intBinding(set, \.seconds), placeholder: "–", decimals: false).frame(width: 70)
            case .distanceDuration:
                NumberField(value: Binding(get: { set.wrappedValue.distance.map(unit.fromMetres) },
                                           set: { set.wrappedValue.distance = $0.map(unit.toMetres) }),
                            placeholder: "–", decimals: true)
                    .frame(width: 60)
                NumberField(value: Binding(get: { set.wrappedValue.seconds.map { Double($0) / 60 } },
                                           set: { set.wrappedValue.seconds = $0.map { Int(($0 * 60).rounded()) } }),
                            placeholder: "–", decimals: true)
                    .frame(width: 50)
            }
            Color.clear.frame(width: 34, height: 1)
        }
    }

    private func intBinding(_ set: Binding<PlannedSet>, _ key: WritableKeyPath<PlannedSet, Int?>) -> Binding<Double?> {
        Binding(get: { set.wrappedValue[keyPath: key].map(Double.init) },
                set: { set.wrappedValue[keyPath: key] = $0.map { Int($0.rounded()) } })
    }

    private func load() {
        guard let routine, items.isEmpty else { return }
        name = routine.name
        folder = routine.folder
        items = routine.orderedExercises.map { e in
            Item(exerciseID: e.exerciseID, restSeconds: e.restSeconds, superset: e.supersetGroup,
                 sets: e.orderedSets.map { PlannedSet(kind: $0.kind, weight: $0.weight, reps: $0.reps, seconds: $0.seconds, distance: $0.distance) })
        }
    }

    private func save() {
        let target = routine ?? Routine(name: name)
        target.name = name.trimmingCharacters(in: .whitespaces)
        if routine == nil || target.folder != folder {
            target.order = (allRoutines.filter { $0.folder == folder && $0 != target }.map(\.order).max() ?? -1) + 1
        }
        target.folder = folder
        for old in target.exercises { context.delete(old) }
        target.exercises = items.enumerated().map { i, item in
            let e = RoutineExercise(exerciseID: item.exerciseID, order: i, restSeconds: item.restSeconds, supersetGroup: item.superset)
            e.sets = item.sets.enumerated().map { j, s in
                RoutineSet(order: j, kind: s.kind, weight: s.weight, reps: s.reps, seconds: s.seconds, distance: s.distance)
            }
            return e
        }
        if routine == nil { context.insert(target) }
        context.saveOrLog()
    }
}

/// Drag to reorder the exercises of a routine being edited.
struct ReorderItemsView: View {
    @Binding var items: [RoutineEditorView.Item]

    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(items) { item in
                    HStack(spacing: 12) {
                        ExerciseThumbnail(info: catalog[item.exerciseID], size: 36)
                        Text(catalog.name(item.exerciseID))
                    }
                }
                .onMove { items.move(fromOffsets: $0, toOffset: $1) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder Exercises")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.bold() }
            }
        }
    }
}
