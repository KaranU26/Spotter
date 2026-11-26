import SwiftData
import SwiftUI

/// Workout tab: quick start and routines.
struct WorkoutHomeView: View {
    @Environment(WorkoutSession.self) private var session
    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.modelContext) private var context
    @Query(sort: \Routine.createdAt, order: .reverse) private var routines: [Routine]

    @State private var editing: Routine?
    @State private var creating = false
    @State private var confirmReplace: Routine?
    @State private var deleting: Routine?

    var body: some View {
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

            Section {
                if routines.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No routines yet").font(.headline)
                        Text("Save a set of exercises you repeat, like Push, Pull or Legs, and start it in one tap.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
                ForEach(routines) { routine in
                    RoutineCard(routine: routine) {
                        if session.isActive { confirmReplace = routine } else { session.start(routine) }
                    }
                    .contextMenu {
                        Button("Edit", systemImage: "pencil") { editing = routine }
                        Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(routine) }
                        Button("Delete", systemImage: "trash", role: .destructive) { deleting = routine }
                    }
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) { deleting = routine }
                        Button("Edit", systemImage: "pencil") { editing = routine }.tint(.gray)
                    }
                }
            } header: {
                HStack {
                    Text("Routines")
                    Spacer()
                    Button {
                        creating = true
                    } label: {
                        Label("New", systemImage: "plus").font(.subheadline.weight(.semibold))
                    }
                }
            }
        }
        .navigationTitle("Workout")
        .sheet(isPresented: $creating) {
            RoutineEditorView(routine: nil)
        }
        .sheet(item: $editing) { routine in
            RoutineEditorView(routine: routine)
        }
        .alert("A workout is already in progress", isPresented: Binding(get: { confirmReplace != nil }, set: { if !$0 { confirmReplace = nil } })) {
            Button("Resume Current", role: .cancel) { session.isExpanded = true }
        } message: {
            Text("Finish or discard it before starting \(confirmReplace?.name ?? "another").")
        }
        .confirmationDialog("Delete \(deleting?.name ?? "routine")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete Routine", role: .destructive) {
                if let deleting { context.delete(deleting) }
                deleting = nil
            }
        } message: {
            Text("Past workouts started from it are kept.")
        }
    }

    private func duplicate(_ routine: Routine) {
        let copy = Routine(name: "\(routine.name) Copy")
        for planned in routine.orderedExercises {
            let e = RoutineExercise(exerciseID: planned.exerciseID, order: planned.order, restSeconds: planned.restSeconds)
            e.sets = planned.orderedSets.map { RoutineSet(order: $0.order, kind: $0.kind, weight: $0.weight, reps: $0.reps, seconds: $0.seconds) }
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
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(routine.name).font(.headline)
                    Text(routine.orderedExercises.map { catalog.name($0.exerciseID) }.joined(separator: ", "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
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

/// Create or edit a routine: name, exercises, target sets, rest.
struct RoutineEditorView: View {
    let routine: Routine?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(ExerciseCatalog.self) private var catalog
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg

    @State private var name = ""
    @State private var items: [Item] = []
    @State private var showPicker = false

    struct Item: Identifiable {
        let id = UUID()
        var exerciseID: String
        var restSeconds: Int
        var sets: [PlannedSet]
    }

    struct PlannedSet: Identifiable {
        let id = UUID()
        var kind: SetKind = .normal
        var weight: Double?
        var reps: Int?
        var seconds: Int?
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Routine name", text: $name).font(.headline)
                }
                ForEach($items) { $item in
                    let info = catalog[item.exerciseID]
                    let tracking = info?.tracking ?? .weightReps
                    Section {
                        HStack {
                            ExerciseThumbnail(info: info, size: 40)
                            Text(catalog.name(item.exerciseID)).font(.headline)
                            Spacer()
                            Menu {
                                Button("Move Up", systemImage: "arrow.up") { move(item.id, by: -1) }
                                Button("Move Down", systemImage: "arrow.down") { move(item.id, by: 1) }
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    items.removeAll { $0.id == item.id }
                                }
                            } label: {
                                Image(systemName: "ellipsis").frame(width: 32, height: 32)
                            }
                        }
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
                        Button {
                            let last = item.sets.last
                            item.sets.append(PlannedSet(weight: last?.weight, reps: last?.reps, seconds: last?.seconds))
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
            .onAppear(perform: load)
        }
    }

    private func plannedRow(_ set: Binding<PlannedSet>, number: Int, tracking: Tracking) -> some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Set type", selection: set.kind) {
                    ForEach(SetKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            } label: {
                Text(set.wrappedValue.kind.badge ?? "\(number)")
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            }
            .frame(width: 34)
            Spacer().frame(maxWidth: .infinity)
            switch tracking {
            case .weightReps, .weightedReps:
                NumberField(value: Binding(get: { set.wrappedValue.weight.map(unit.fromKg) },
                                           set: { set.wrappedValue.weight = $0.map(unit.toKg) }),
                            placeholder: "–", decimals: true)
                    .frame(width: 64)
                NumberField(value: intBinding(set, \.reps), placeholder: "–", decimals: false).frame(width: 52)
            case .reps:
                NumberField(value: intBinding(set, \.reps), placeholder: "–", decimals: false).frame(width: 64)
            case .duration:
                NumberField(value: intBinding(set, \.seconds), placeholder: "–", decimals: false).frame(width: 64)
            }
            Color.clear.frame(width: 36, height: 1)
        }
    }

    private func intBinding(_ set: Binding<PlannedSet>, _ key: WritableKeyPath<PlannedSet, Int?>) -> Binding<Double?> {
        Binding(get: { set.wrappedValue[keyPath: key].map(Double.init) },
                set: { set.wrappedValue[keyPath: key] = $0.map { Int($0.rounded()) } })
    }

    private func move(_ id: UUID, by offset: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }), items.indices.contains(i + offset) else { return }
        items.swapAt(i, i + offset)
    }

    private func load() {
        guard let routine, items.isEmpty else { return }
        name = routine.name
        items = routine.orderedExercises.map { e in
            Item(exerciseID: e.exerciseID, restSeconds: e.restSeconds,
                 sets: e.orderedSets.map { PlannedSet(kind: $0.kind, weight: $0.weight, reps: $0.reps, seconds: $0.seconds) })
        }
    }

    private func save() {
        let target = routine ?? Routine(name: name)
        target.name = name.trimmingCharacters(in: .whitespaces)
        for old in target.exercises { context.delete(old) }
        target.exercises = items.enumerated().map { i, item in
            let e = RoutineExercise(exerciseID: item.exerciseID, order: i, restSeconds: item.restSeconds)
            e.sets = item.sets.enumerated().map { j, s in RoutineSet(order: j, kind: s.kind, weight: s.weight, reps: s.reps, seconds: s.seconds) }
            return e
        }
        if routine == nil { context.insert(target) }
        try? context.save()
    }
}
