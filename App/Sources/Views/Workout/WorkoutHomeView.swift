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

/// Workout tab: this week, the routine that's due on the stage, then all routines by folder.
struct WorkoutHomeView: View {
    @Environment(WorkoutSession.self) private var session
    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: [SortDescriptor(\Routine.order), SortDescriptor(\Routine.createdAt)]) private var routines: [Routine]
    @Query(filter: #Predicate<Workout> { $0.endedAt != nil }, sort: \Workout.startedAt, order: .reverse)
    private var finished: [Workout]
    @AppStorage(RoutineFolders.key) private var storedFolders = ""

    @State private var editing: Routine?
    @State private var creating = false
    @Environment(\.overlay) private var overlay
    /// Folder chip: nil shows every routine.
    @State private var folder: String?

    var body: some View {
        let folders = RoutineFolders.all(stored: storedFolders, routines: routines)
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                // Today's workout leads, with Start on the first screen; the week is a strip under it.
                hero
                ThisWeekStrip(workouts: Array(finished.prefix(60)), streak: Stats.streak(finished))
                if !routines.isEmpty || !folders.isEmpty {
                    routinesSection(folders: folders)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 32)
        }
        .background(Theme.ink)
        .navigationTitle(Date.now.formatted(.dateTime.weekday(.wide)))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    overlay.menu("Create", [[
                        .action("New routine", icon: "list.bullet.rectangle", subtitle: "Exercises and target sets you repeat") { creating = true },
                        .action("New folder", icon: "folder.badge.plus", subtitle: "Group routines, like a program") { promptFolder(nil) },
                    ]])
                } label: {
                    Label("New", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $creating) {
            RoutineEditorView(routine: nil).overlayHost()
        }
        .sheet(item: $editing) { routine in
            RoutineEditorView(routine: routine).overlayHost()
        }
    }

    // MARK: Hero

    /// An opaque sheet or full-screen cover is over the hero, so its 3D view can stop drawing.
    private var coversHero: Bool {
        creating || editing != nil || session.isExpanded || session.justFinished != nil
    }

    /// The routine you did longest ago.
    private var upNext: Routine? {
        routines.filter { !$0.exercises.isEmpty }
            .min { ($0.lastStartedAt ?? .distantPast) < ($1.lastStartedAt ?? .distantPast) }
    }

    @ViewBuilder
    private var hero: some View {
        if session.isActive, let workout = session.workout {
            let current = workout.orderedExercises.first { $0.sets.contains { !$0.completed } } ?? workout.orderedExercises.last
            let done = workout.completedSets.count, total = workout.exercises.flatMap(\.sets).count
            VStack(alignment: .leading, spacing: 18) {
                HeroStage(info: current.flatMap { catalog[$0.exerciseID] },
                          caption: current.map { "Now: \(catalog.name($0.exerciseID))" }, active: !coversHero)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        LiveDot()
                        Text(workout.startedAt, style: .timer)
                            .font(.number(15, .semibold))
                            .foregroundStyle(Theme.signalText)
                    }
                    Text(workout.name).font(.display(34, .heavy)).foregroundStyle(Theme.chalk)
                        .lineLimit(2).minimumScaleFactor(0.7)
                    Text("\(done) of \(total) sets done")
                        .font(.system(size: TypeScale.size(15))).foregroundStyle(Theme.ash)
                    ProgressView(value: Double(done), total: Double(max(total, 1)))
                        .tint(Theme.signal)
                        .padding(.top, 4)
                        .accessibilityHidden(true)
                }
                Button("Resume workout") { session.isExpanded = true }
                    .buttonStyle(.primaryLarge)
            }
        } else if let routine = upNext {
            let first = routine.orderedExercises.first
            VStack(alignment: .leading, spacing: 18) {
                HeroStage(info: first.flatMap { catalog[$0.exerciseID] },
                          caption: first.map { "First up: \(catalog.name($0.exerciseID))" }, active: !coversHero)
                VStack(alignment: .leading, spacing: 6) {
                    Text(lastDone(routine))
                        .font(.system(size: TypeScale.size(14), weight: .semibold))
                        .foregroundStyle(Theme.signalText)
                    Text(routine.name).font(.display(34, .heavy)).foregroundStyle(Theme.chalk)
                        .lineLimit(2).minimumScaleFactor(0.7)
                    Text(summary(routine)).font(.system(size: TypeScale.size(15))).foregroundStyle(Theme.ash)
                }
                HStack(spacing: 10) {
                    Button("Start \(routine.name)") { start(routine) }
                        .buttonStyle(.primaryLarge)
                    Button {
                        session.startEmpty()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 18, weight: .bold))
                            .frame(width: 54, height: 54)
                            .background(Theme.steel, in: Circle())
                            .foregroundStyle(Theme.chalk)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Start empty workout")
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 18) {
                HeroStage(info: catalog["back-squat"] ?? catalog.exercises.first, caption: nil, active: !coversHero)
                VStack(alignment: .leading, spacing: 6) {
                    Text(finished.isEmpty ? "Log your first workout" : "Start a workout")
                        .font(.display(30, .heavy)).foregroundStyle(Theme.chalk)
                    Text(finished.isEmpty ? "Add exercises as you go, or save a routine you repeat, like Push, Pull or Legs."
                                          : "Add exercises as you go, or save a routine to start it in one tap next time.")
                        .font(.system(size: TypeScale.size(15))).foregroundStyle(Theme.ash)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 10) {
                    Button("Start empty workout") { session.startEmpty() }
                        .buttonStyle(.primaryLarge)
                    Button("New routine") { creating = true }
                        .buttonStyle(.secondary)
                }
            }
        }
    }

    private func lastDone(_ routine: Routine) -> String {
        guard let last = routine.lastStartedAt else { return "Up next" }
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: last),
                                                   to: Calendar.current.startOfDay(for: .now)).day ?? 0
        switch days {
        case 0: return "Last done today"
        case 1: return "Up next, last done yesterday"
        default: return "Up next, last done \(days) days ago"
        }
    }

    private func summary(_ routine: Routine) -> String {
        let exercises = routine.exercises.count
        let sets = routine.exercises.reduce(0) { $0 + $1.sets.count }
        return "\(exercises) exercise\(exercises == 1 ? "" : "s"), \(sets) set\(sets == 1 ? "" : "s")"
    }

    private func start(_ routine: Routine) {
        guard session.isActive else {
            session.start(routine)
            return
        }
        overlay.confirm("A workout is already going", message: "Finish or discard it before starting \(routine.name).",
                        confirm: "Open current workout", cancel: "Not now") { session.isExpanded = true }
    }

    // MARK: Routines

    private func routinesSection(folders: [String]) -> some View {
        let shown = routines.filter { folder == nil || $0.folder == folder }
        return VStack(alignment: .leading, spacing: 14) {
            SectionHeading(title: "Routines") {
                if let folder {
                    Button {
                        overlay.menu(folder, [
                            [.action("Rename folder", icon: "pencil") { promptFolder(folder) }],
                            [.action("Delete folder", icon: "trash", subtitle: "Its routines move to My Routines", destructive: true) {
                                deleteFolder(folder)
                            }],
                        ])
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .bold))
                            .frame(width: 36, height: 30)
                            .foregroundStyle(Theme.chalk)
                            .minimumHitTarget()
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Folder options")
                }
            }
            if !folders.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Chip(title: "All", selected: folder == nil) { withAnimation(Motion.response(reduceMotion)) { folder = nil } }
                        ForEach(folders, id: \.self) { name in
                            Chip(title: name, selected: folder == name) { withAnimation(Motion.response(reduceMotion)) { folder = name } }
                        }
                    }
                }
                .scrollClipDisabled()
            }
            if shown.isEmpty, folder != nil {
                Text(folder.map { "Nothing in \($0) yet. Press and hold a routine to move it here." } ?? "No routines yet.")
                    .font(.system(size: TypeScale.size(15)))
                    .foregroundStyle(Theme.ash)
                    .padding(.vertical, 8)
            }
            VStack(spacing: 10) {
                ForEach(shown) { routine in
                    RoutineRow(routine: routine, onStart: { start(routine) }, onOpen: { openRoutine(routine, folders: folders) })
                        .transition(Motion.transition(.opacity.combined(with: .scale(scale: 0.97)), reduceMotion: reduceMotion))
                }
            }
        }
    }

    /// The routine's own sheet: what's in it, then everything you can do with it.
    private func openRoutine(_ routine: Routine, folders: [String]) {
        let siblings = routines.filter { $0.folder == routine.folder }
        let i = siblings.firstIndex(of: routine)
        var arrange: [MenuItem] = [
            .submenu("Move to folder", icon: "folder", subtitle: routine.folder ?? RoutineFolders.none, [
                ([RoutineFolders.none] + folders).map { name in
                    let target: String? = name == RoutineFolders.none ? nil : name
                    return .action(name, checked: routine.folder == target) { withAnimation(Motion.snappy) { move(routine, to: target) } }
                },
            ]),
        ]
        if let i, i > 0 { arrange.append(.action("Move up", icon: "arrow.up") { reorder(siblings, from: i, to: i - 1) }) }
        if let i, i < siblings.count - 1 { arrange.append(.action("Move down", icon: "arrow.down") { reorder(siblings, from: i, to: i + 1) }) }
        let exercises = routine.orderedExercises.map { catalog.name($0.exerciseID) }
        overlay.menu(routine.name, subtitle: exercises.isEmpty ? "No exercises yet" : exercises.joined(separator: ", "), [
            [.action("Start workout", icon: "play.fill", disabled: routine.exercises.isEmpty) { start(routine) },
             .action("Edit routine", icon: "pencil") { editing = routine },
             .action("Duplicate", icon: "plus.square.on.square") { duplicate(routine) }],
            arrange,
            [.action("Delete routine", icon: "trash", destructive: true) { confirmDelete(routine) }],
        ])
    }

    private func confirmDelete(_ routine: Routine) {
        overlay.confirm("Delete \(routine.name)?", message: "Past workouts started from it are kept.",
                        confirm: "Delete routine", destructive: true) {
            withAnimation(Motion.snappy) { context.delete(routine) }
        }
    }

    private func promptFolder(_ original: String?) {
        overlay.prompt(original == nil ? "New folder" : "Rename folder", placeholder: "Folder name",
                       initial: original ?? "", confirm: original == nil ? "Create" : "Rename") { name in
            saveFolder(name, original: original)
        }
    }

    private func reorder(_ siblings: [Routine], from: Int, to: Int) {
        var list = siblings
        list.swapAt(from, to)
        withAnimation(Motion.snappy) {
            for (i, r) in list.enumerated() { r.order = i }
        }
    }

    private func move(_ routine: Routine, to folder: String?) {
        routine.folder = folder
        routine.order = (routines.filter { $0.folder == folder }.map(\.order).max() ?? -1) + 1
    }

    private func saveFolder(_ name: String, original: String?) {
        guard name != RoutineFolders.none else { return }
        var names = storedFolders.split(separator: "\n").map(String.init)
        if let original {
            names.removeAll { $0 == original }
            for routine in routines where routine.folder == original { routine.folder = name }
            if folder == original { folder = name }
        }
        if !names.contains(name) { names.append(name) }
        storedFolders = names.joined(separator: "\n")
        overlay.toast(original == nil ? "Folder created" : "Folder renamed", icon: "folder.fill")
    }

    /// Removes the folder; its routines move to My Routines.
    private func deleteFolder(_ name: String) {
        for routine in routines where routine.folder == name { move(routine, to: nil) }
        storedFolders = storedFolders.split(separator: "\n").map(String.init).filter { $0 != name }.joined(separator: "\n")
        withAnimation(Motion.snappy) { folder = nil }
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
        withAnimation(Motion.snappy) { context.insert(copy) }
        overlay.toast("Duplicated \(routine.name)", icon: "plus.square.on.square")
    }
}

/// A routine in the list: name, what's in it, and a start button. Tap the row to edit.
struct RoutineRow: View {
    let routine: Routine
    let onStart: () -> Void
    let onOpen: () -> Void
    @Environment(ExerciseCatalog.self) private var catalog

    var body: some View {
        let exercises = routine.orderedExercises
        let sets = exercises.reduce(0) { $0 + $1.sets.count }
        HStack(alignment: .center, spacing: 14) {
            Button(action: onOpen) {
                HStack(spacing: 14) {
                    ExerciseThumbnail(info: exercises.first.flatMap { catalog[$0.exerciseID] }, size: 76, cornerRadius: 18)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(routine.name)
                            .font(.display(16, .bold))
                            .foregroundStyle(Theme.chalk)
                            .lineLimit(1)
                        Text(exercises.isEmpty ? "No exercises yet" : exercises.map { catalog.name($0.exerciseID) }.joined(separator: ", "))
                            .font(.system(size: TypeScale.size(13)))
                            .foregroundStyle(Theme.ash)
                            .lineLimit(1)
                        HStack(spacing: 12) {
                            Label("\(exercises.count) exercise\(exercises.count == 1 ? "" : "s")", systemImage: "figure.strengthtraining.traditional")
                            Label("\(sets) set\(sets == 1 ? "" : "s")", systemImage: "square.stack")
                        }
                        .font(.system(size: TypeScale.size(12), weight: .medium))
                        .foregroundStyle(Theme.chalk.opacity(0.7))
                        .labelStyle(TightLabelStyle())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.pressable)
            .accessibilityHint("Routine options")

            Button(action: onStart) {
                Image(systemName: "play.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
                    .background(Theme.chalk, in: Circle())
            }
            .buttonStyle(.pressable)
            .disabled(exercises.isEmpty)
            .opacity(exercises.isEmpty ? 0.3 : 1)
            .accessibilityLabel("Start \(routine.name)")
        }
        .cardSurface(padding: 10)
    }
}

/// Icon and title, close together.
struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: TypeScale.size(11), weight: .semibold))
            configuration.title
        }
    }
}

/// Small pulsing dot for "happening now".
struct LiveDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var on = false

    var body: some View {
        Circle()
            .fill(Theme.signal)
            .frame(width: 8, height: 8)
            .overlay(Circle().stroke(Theme.signal.opacity(on ? 0 : 0.6), lineWidth: on ? 8 : 0))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { on = true }
            }
            .accessibilityHidden(true)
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
    @Environment(\.overlay) private var overlay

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
                    TextField("Routine name", text: $name)
                        .font(.display(20, .heavy))
                        .foregroundStyle(Theme.chalk)
                        .padding(.vertical, 6)
                    ValueRow(title: "Folder", icon: "folder", value: folder ?? RoutineFolders.none) {
                        let names = [RoutineFolders.none] + RoutineFolders.all(stored: storedFolders, routines: allRoutines)
                        overlay.choose("Folder", options: names.map { Choice($0 == RoutineFolders.none ? nil : Optional($0), $0) },
                                       selected: folder) { folder = $0 }
                    }
                    .listRowInsets(EdgeInsets())
                }
                ForEach($items) { $item in
                    let info = catalog[item.exerciseID]
                    let tracking = info?.tracking ?? .weightReps
                    let letter = item.superset.flatMap { letters[$0] }
                    Section {
                        HStack {
                            ExerciseThumbnail(info: info, size: 40)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(catalog.name(item.exerciseID)).font(.display(16, .bold)).foregroundStyle(Theme.chalk)
                                if let letter { SupersetTag(letter: letter) }
                            }
                            Spacer()
                            menu(for: item)
                        }
                        .listRowBackground(SupersetRowBackground(letter: letter))
                        ValueRow(title: "Rest timer", icon: "timer",
                                 value: item.restSeconds == 0 ? "Off" : Durations.clock(item.restSeconds)) {
                            let binding = $item
                            overlay.choose("Rest timer", options: ExerciseLogSection.restChoices, selected: item.restSeconds,
                                           layout: .grid(columns: 5)) { binding.wrappedValue.restSeconds = $0 }
                        }
                        .listRowInsets(EdgeInsets())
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
                .environment(\.exerciseDetailInsideEditor, true)
                .overlayHost()
            }
            .sheet(isPresented: $reordering, onDismiss: normalizeSupersets) {
                ReorderItemsView(items: $items).overlayHost()
            }
            .onAppear(perform: load)
        }
    }

    private func menu(for item: Item) -> some View {
        let index = items.firstIndex { $0.id == item.id } ?? 0
        let hasNext = index + 1 < items.count
        return Button {
            var main: [MenuItem] = []
            if hasNext { main.append(.action("Superset with next", icon: "link") { withAnimation(Motion.snappy) { supersetWithNext(index) } }) }
            if item.superset != nil {
                main.append(.action("Remove from superset", icon: "link.badge.plus") {
                    withAnimation(Motion.snappy) {
                        items[index].superset = nil
                        normalizeSupersets()
                    }
                })
            }
            main.append(.action("Reorder exercises", icon: "arrow.up.arrow.down") { reordering = true })
            let id = item.id
            overlay.menu(catalog.name(item.exerciseID), [main, [.action("Remove exercise", icon: "trash", destructive: true) {
                withAnimation(Motion.snappy) {
                    items.removeAll { $0.id == id }
                    normalizeSupersets()
                }
            }]])
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Theme.chalk)
                .frame(width: 34, height: 34)
                .background(Theme.steel, in: Circle())
                .minimumHitTarget()
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Exercise options")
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
            Button {
                overlay.choose("Set \(number)", subtitle: "What kind of set is this?", options: SetKind.choices,
                               selected: set.wrappedValue.kind, layout: .grid(columns: 2)) { set.wrappedValue.kind = $0 }
            } label: {
                Text(set.wrappedValue.kind.badge ?? "\(number)")
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(SetText.color(set.wrappedValue.kind))
                    .frame(width: 30, height: 30)
                    .background(Theme.steel.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                    .minimumHitTarget(width: false)
            }
            .frame(width: 32)
            Spacer().frame(maxWidth: .infinity)
            switch tracking {
            case .weightReps, .weightedReps, .assistedReps:
                NumberField(value: Binding(get: { set.wrappedValue.weight.map(unit.fromKg) },
                                           set: { set.wrappedValue.weight = $0.map(unit.toKg) }),
                            placeholder: "–", decimals: true)
                    .frame(width: SetTable.width(60))
                NumberField(value: intBinding(set, \.reps), placeholder: "–", decimals: false).frame(width: SetTable.width(50))
            case .reps:
                NumberField(value: intBinding(set, \.reps), placeholder: "–", decimals: false).frame(width: SetTable.width(70))
            case .duration:
                NumberField(value: intBinding(set, \.seconds), placeholder: "–", decimals: false).frame(width: SetTable.width(70))
            case .distanceDuration:
                NumberField(value: Binding(get: { set.wrappedValue.distance.map(unit.fromMetres) },
                                           set: { set.wrappedValue.distance = $0.map(unit.toMetres) }),
                            placeholder: "–", decimals: true)
                    .frame(width: SetTable.width(60))
                NumberField(value: Binding(get: { set.wrappedValue.seconds.map { Double($0) / 60 } },
                                           set: { set.wrappedValue.seconds = $0.map { Int(($0 * 60).rounded()) } }),
                            placeholder: "–", decimals: true)
                    .frame(width: SetTable.width(50))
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


// MARK: Hero stage

/// The 3D athlete large at the top of Home, held at the exercise's own angle, with what it's showing.
struct HeroStage: View {
    let info: ExerciseInfo?
    let caption: String?
    var active = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.stage, style: .continuous)
        ZStack(alignment: .topLeading) {
            if let info {
                ExerciseAnimationView(info: info, outline: 1.5, spin: false, active: active, interactive: false,
                                      figureAccessibilityHidden: true)
            } else {
                LinearGradient(colors: [Theme.stageTop, Theme.stageFloor], startPoint: .top, endPoint: .bottom)
            }
            if let caption {
                Text(caption)
                    .font(.system(size: TypeScale.size(13), weight: .semibold))
                    .foregroundStyle(Theme.chalk)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Theme.raised.opacity(0.88), in: Capsule())
                    .padding(14)
            }
        }
        // Tall enough to be the hero, short enough that Start stays on the first screen of a small iPhone.
        .containerRelativeFrame(.vertical) { height, _ in min(340, max(240, height * 0.36)) }
        .frame(maxWidth: .infinity)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.rule.opacity(0.6)))
    }
}

// MARK: This week

/// The week as seven days: trained days are ticked, today is ringed. The streak sits beside it and the
/// weekly goal underneath; tap the goal to change it.
struct ThisWeekStrip: View {
    let workouts: [Workout]
    let streak: Int

    @AppStorage("weeklyGoal") private var goal = 3
    @Environment(\.overlay) private var overlay

    var body: some View {
        let calendar = Calendar.current
        let start = calendar.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        let thisWeek = workouts.filter { $0.startedAt >= start }
        let trained = Set(thisWeek.map { calendar.startOfDay(for: $0.startedAt) })
        let done = thisWeek.count
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("This week").font(.display(20, .bold)).foregroundStyle(Theme.chalk)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if streak > 0 {
                    HStack(spacing: 5) {
                        Image(systemName: "flame.fill").foregroundStyle(Theme.signal).accessibilityHidden(true)
                        Text("\(streak)-week streak").foregroundStyle(Theme.chalk)
                    }
                    .font(.system(size: TypeScale.size(14), weight: .semibold))
                }
            }
            HStack(spacing: 0) {
                ForEach(days, id: \.self) { day in
                    dayCell(day, trained: trained.contains(calendar.startOfDay(for: day)), calendar: calendar)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(daysLabel(days, trained: trained, calendar: calendar))
            Button {
                overlay.choose("Weekly goal", subtitle: "How many workouts a week you're aiming for.",
                               options: (1...7).map { Choice($0, "\($0)") }, selected: goal, layout: .grid(columns: 4)) { goal = $0 }
            } label: {
                HStack(spacing: 6) {
                    Text(done >= goal ? "Goal done, \(done) workout\(done == 1 ? "" : "s") so far"
                                      : "\(done) of \(goal) workouts")
                        .foregroundStyle(done >= goal ? Theme.chalk : Theme.ash)
                    Spacer(minLength: 8)
                    Text("Goal \(goal) a week").foregroundStyle(Theme.ash)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.ash)
                }
                .font(.system(size: TypeScale.size(15), weight: .medium))
                .minimumHitTarget(width: false)
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("\(done) of \(goal) workouts this week")
            .accessibilityHint("Changes the weekly goal")
        }
    }

    private func dayCell(_ day: Date, trained: Bool, calendar: Calendar) -> some View {
        let today = calendar.isDateInToday(day)
        let future = day > .now && !today
        return VStack(spacing: 8) {
            Text(day.formatted(.dateTime.weekday(.narrow)))
                .font(.system(size: TypeScale.size(12), weight: .semibold))
                .foregroundStyle(today ? Theme.chalk : Theme.ash)
            ZStack {
                if trained {
                    Circle().fill(Theme.signal)
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .heavy)).foregroundStyle(Theme.ink)
                } else {
                    Circle().fill(future ? Color.clear : Theme.steel.opacity(0.7))
                    if today { Circle().strokeBorder(Theme.chalk, lineWidth: 2) }
                    if future { Circle().strokeBorder(Theme.steel, lineWidth: 1.5) }
                    Text(day.formatted(.dateTime.day()))
                        .font(.number(14, .bold))
                        .foregroundStyle(today ? Theme.chalk : Theme.ash)
                }
            }
            .frame(width: 38, height: 38)
        }
    }

    private func daysLabel(_ days: [Date], trained: Set<Date>, calendar: Calendar) -> String {
        let names = days.filter { trained.contains(calendar.startOfDay(for: $0)) }.map { $0.formatted(.dateTime.weekday(.wide)) }
        return names.isEmpty ? "No workouts yet this week" : "Trained on " + names.formatted(.list(type: .and))
    }
}
