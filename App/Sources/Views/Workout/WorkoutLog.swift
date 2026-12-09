import SwiftData
import SwiftUI

/// Things the exercise card menu can ask for.
enum ExerciseAction {
    case replace, superset, removeFromSuperset, reorder, warmups, plates, remove
}

/// The exercise list of a workout, shared by live logging and editing a finished workout.
/// The caller supplies what goes above and below the exercises and what ticking a set does.
struct WorkoutLogList<Header: View, Footer: View>: View {
    let editor: WorkoutEditor
    let onToggle: (WorkoutSet, WorkoutExercise, WorkoutSet?) -> Void
    /// True while the owner has something large presented over the whole list (the Finish sheet).
    var parentCovers = false
    @ViewBuilder var header: Header
    @ViewBuilder var footer: Footer

    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.keypad) private var keypad
    @Environment(\.overlay) private var overlay
    @State private var previous: [String: [WorkoutSet]] = [:]
    /// All-time bests before this workout, for flagging records as they happen.
    @State private var bests: [String: ExerciseRecords] = [:]
    @State private var showPicker = false
    @State private var replacing: WorkoutExercise?
    @State private var pairing: WorkoutExercise?
    @State private var reordering = false
    @State private var warmingUp: WorkoutExercise?
    @State private var plates: WorkoutExercise?
    /// Where the medium-detent sheets (superset, warm-up, plates) currently sit.
    @State private var detent: PresentationDetent = .medium

    var body: some View {
        let workout = editor.workout
        let entries = workout.orderedExercises
        let letters = Superset.letters(for: entries.map(\.supersetGroup))
        ScrollViewReader { proxy in
        List {
            header

            ForEach(entries) { entry in
                ExerciseLogSection(entry: entry, previous: previous[entry.exerciseID] ?? [], best: bests[entry.exerciseID], editor: editor,
                                   supersetLetter: entry.supersetGroup.flatMap { letters[$0] },
                                   onToggle: { set, prev in onToggle(set, entry, prev) },
                                   onAction: { handle($0, entry) }, covered: covered)
            }

            Section {
                Button {
                    showPicker = true
                } label: {
                    Label("Add exercise", systemImage: "plus")
                }
                .buttonStyle(.primaryLarge)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                footer
            }
        }
        .listSectionSpacing(16)
        .inkList()
        .onChange(of: keypad?.activeScrollID) { _, id in
            // Row ids are `WorkoutSet.rowID` (AnyHashable), the same type `ForEach` is keyed by, so scrollTo matches.
            guard let row = id else { return }
            // Wait for the keypad's inset to reach the list, then lift the row into the space above it.
            Task {
                try? await Task.sleep(for: .milliseconds(80))
                withAnimation(Motion.snappy) { proxy.scrollTo(row, anchor: UnitPoint(x: 0.5, y: 0.75)) }
            }
        }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationDestination(for: ExerciseInfo.self) { ExerciseDetailView(info: $0, showsStart: false).environment(\.exerciseDetailInsideEditor, true) }
        .task(id: workout.exercises.map(\.exerciseID)) {
            for id in Set(workout.exercises.map(\.exerciseID)) where previous[id] == nil {
                let sessions = Stats.sessions(of: id, in: editor.context).filter { $0.workout != workout }
                previous[id] = sessions.first { $0.date < workout.startedAt }?.sets ?? []
                let earlier = sessions.filter { $0.date < workout.startedAt }
                if !earlier.isEmpty { bests[id] = ExerciseRecords(sets: earlier.flatMap(\.sets), tracking: catalog[id]?.tracking ?? .weightReps) }
            }
        }
        .sheet(isPresented: $showPicker) {
            ExercisePickerView { editor.add($0) }.environment(\.exerciseDetailInsideEditor, true).overlayHost()
        }
        .sheet(item: $replacing) { entry in
            ExercisePickerView(title: "Replace Exercise", allowsMultiple: false, similarTo: entry.exerciseID) { picked in
                if let info = picked.first {
                    editor.replace(entry, with: info, previousTracking: catalog[entry.exerciseID]?.tracking)
                }
            }
            .environment(\.exerciseDetailInsideEditor, true)
            .overlayHost()
        }
        .sheet(item: $pairing, onDismiss: { detent = .medium }) { entry in
            SupersetPickerView(entry: entry, editor: editor)
                .presentationDetents([.medium, .large], selection: $detent)
                .overlayHost()
        }
        .sheet(isPresented: $reordering) {
            ReorderExercisesView(editor: editor).overlayHost()
        }
        .sheet(item: $warmingUp, onDismiss: { detent = .medium }) { entry in
            WarmupView(entry: entry, editor: editor, previous: previous[entry.exerciseID] ?? [])
                .presentationDetents([.medium, .large], selection: $detent)
                .overlayHost()
        }
        .sheet(item: $plates, onDismiss: { detent = .medium }) { entry in
            PlateCalculatorView(targetKg: Self.plateTarget(entry, previous: previous[entry.exerciseID] ?? []))
                .presentationDetents([.medium, .large], selection: $detent)
                .overlayHost()
        }
    }

    /// A sheet hides the list, so expanded form animations can stop drawing. The Add and Replace pickers and the
    /// reorder sheet set no detents (always large); superset, warm-up and plates count only once dragged to large.
    private var covered: Bool {
        let largeOnly = showPicker || replacing != nil || reordering
        let adjustable = pairing != nil || warmingUp != nil || plates != nil
        return parentCovers || largeOnly || (adjustable && detent == .large)
    }

    private func handle(_ action: ExerciseAction, _ entry: WorkoutExercise) {
        switch action {
        case .replace:
            keypad?.close()
            replacing = entry
        case .superset: pairing = entry
        case .removeFromSuperset: withAnimation { editor.removeFromSuperset(entry) }
        case .reorder: reordering = true
        case .warmups: warmingUp = entry
        case .plates: plates = entry
        case .remove:
            let name = catalog.name(entry.exerciseID)
            let snapshot = withAnimation(Motion.snappy) { editor.removeForUndo(entry) }
            keypad?.closeIfDetached()
            Haptics.remove()
            overlay.toast("Removed \(name)", icon: "trash", actionTitle: "Undo", silent: true) {
                withAnimation(Motion.snappy) { editor.restore(snapshot) }
            }
        }
    }

    /// The first working set that still needs doing, else the heaviest one, else last time's heaviest.
    static func plateTarget(_ entry: WorkoutExercise, previous: [WorkoutSet]) -> Double {
        let working = entry.orderedSets.filter { $0.kind != .warmup }
        return working.first { !$0.completed && ($0.weight ?? 0) > 0 }?.weight
            ?? working.compactMap(\.weight).filter { $0 > 0 }.max()
            ?? previous.filter { $0.kind != .warmup }.compactMap(\.weight).max()
            ?? 60
    }
}

/// One exercise in the logger: header, notes, rest timer, set table, add-set button.
struct ExerciseLogSection: View {
    @Bindable var entry: WorkoutExercise
    let previous: [WorkoutSet]
    var best: ExerciseRecords?
    let editor: WorkoutEditor
    let supersetLetter: String?
    let onToggle: (WorkoutSet, WorkoutSet?) -> Void
    let onAction: (ExerciseAction) -> Void
    /// True while a sheet covers the list.
    var covered = false

    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(WorkoutSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @AppStorage("rpeEnabled") private var rpeEnabled = false
    @Environment(\.overlay) private var overlay
    @Environment(\.keypad) private var keypad
    /// The figure demonstrating the lift, opened from the thumbnail.
    @State private var showForm = false

    static let restOptions = [0, 30, 45, 60, 90, 120, 150, 180, 240, 300]

    var body: some View {
        let info = catalog[entry.exerciseID]
        let tracking = info?.tracking ?? .weightReps
        let done = entry.sets.filter(\.completed).count
        Section {
            HStack(spacing: 12) {
                Button {
                    withAnimation(Motion.response(reduceMotion)) { showForm.toggle() }
                } label: {
                    ExerciseThumbnail(info: info, size: 46)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: showForm ? "chevron.up" : "play.fill")
                                .font(.system(size: 8, weight: .heavy))
                                .foregroundStyle(Theme.ink)
                                .frame(width: 16, height: 16)
                                .background(Theme.chalk, in: Circle())
                                .offset(x: 3, y: 3)
                        }
                }
                .buttonStyle(.pressable)
                .disabled(info == nil)
                .accessibilityLabel(showForm ? "Hide demonstration" : "Show demonstration")

                NavigationLink(value: info) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(catalog.name(entry.exerciseID))
                            .font(.display(17, .bold))
                            .foregroundStyle(Theme.chalk)
                            .multilineTextAlignment(.leading)
                        HStack(spacing: 8) {
                            if let supersetLetter { SupersetTag(letter: supersetLetter) }
                            Text("\(done) of \(entry.sets.count) set\(entry.sets.count == 1 ? "" : "s")")
                                .font(.system(size: TypeScale.size(13), weight: .medium).monospacedDigit())
                                .foregroundStyle(done > 0 && done == entry.sets.count ? Theme.signalText : Theme.ash)
                                .contentTransition(.numericText())
                        }
                    }
                }
                .disabled(info == nil)
                Spacer(minLength: 0)
                menu(info: info, tracking: tracking)
            }
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            .listRowBackground(SupersetRowBackground(letter: supersetLetter))

            if showForm, let info {
                ExerciseAnimationView(info: info, active: !covered)
                    .frame(height: 230)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.field + 4, style: .continuous))
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 8, trailing: 12))
                    .listRowBackground(Theme.iron)
                    .transition(Motion.transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)), reduceMotion: reduceMotion))
            }

            TextField("Notes", text: $entry.notes, axis: .vertical)
                .font(.system(size: TypeScale.size(15)))
                .foregroundStyle(Theme.chalk.opacity(0.8))

            if editor.isLive, let suggestion = suggestion(info: info, tracking: tracking) {
                SuggestionRow(suggestion: suggestion, applied: isApplied(suggestion)) {
                    withAnimation(Motion.snappy) { apply(suggestion) }
                }
            }

            if editor.isLive {
                Button {
                    overlay.choose("Rest timer", subtitle: "Starts when you tick a set of \(catalog.name(entry.exerciseID)).",
                                   options: Self.restChoices, selected: entry.restSeconds, layout: .grid(columns: 5)) { entry.restSeconds = $0 }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "timer")
                        Text(restLabel)
                    }
                    .font(.system(size: TypeScale.size(13), weight: .semibold))
                    .foregroundStyle(Theme.chalk)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Theme.steel, in: Capsule())
                    .minimumHitTarget(width: false)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Rest timer, \(restLabel)")
            }

            SetHeaderRow(tracking: tracking, unit: unit, showRPE: rpeEnabled)

            let sets = entry.orderedSets
            ForEach(Array(sets.enumerated()), id: \.element.rowID) { index, set in
                let prev = Self.matchingPrevious(for: index, in: sets, previous: previous)
                let setNumber = number(of: set, in: sets)
                let slot = KeypadSlot(exerciseOrder: entry.order, setIndex: index,
                                      title: "\(catalog.name(entry.exerciseID)), \(set.kind == .normal ? "set \(setNumber)" : set.kind.label.lowercased())",
                                      equipment: info?.equipment,
                                      complete: { toggle(set, Self.currentPrevious(for: set, in: entry, previous: previous), tracking: tracking) },
                                      isCompleted: { set.completed },
                                      previousKey: prev.map { "\($0.rowID)" } ?? "none",
                                      currentPrevious: { Self.currentPrevious(for: set, in: entry, previous: previous) })
                SetRow(set: set, number: setNumber, tracking: tracking, previous: prev, showRPE: rpeEnabled, slot: slot,
                       isRecord: editor.isLive && Self.isRecord(set, tracking: tracking, best: best),
                       restEnd: editor.isLive && session.restAfterSet == set.rowID ? session.restEnd : nil) {
                    dismissKeyboard()
                    toggle(set, Self.currentPrevious(for: set, in: entry, previous: previous), tracking: tracking)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        let snapshot = withAnimation(Motion.snappy) { editor.removeForUndo(set, from: entry) }
                        keypad?.closeIfDetached()
                        Haptics.remove()
                        overlay.toast("Set deleted", icon: "trash", actionTitle: "Undo", silent: true) {
                            withAnimation(Motion.snappy) { editor.restore(snapshot, in: entry) }
                        }
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .tint(Theme.Plate.red)
                }
            }
            .onMove { from, to in editor.moveSets(in: entry, from: from, to: to) }

            Button {
                withAnimation(Motion.response(reduceMotion)) { editor.addSet(to: entry) }
            } label: {
                Label("Add set", systemImage: "plus")
            }
            .buttonStyle(.secondary)
            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 12, trailing: 12))
        }
    }

    private var restLabel: String {
        if supersetLetter != nil, !editor.isLastInSuperset(entry) { return "Rest after superset" }
        return entry.restSeconds == 0 ? "Rest off" : "Rest \(Durations.clock(entry.restSeconds))"
    }

    static let restChoices = restOptions.map { Choice($0, $0 == 0 ? "Off" : Durations.clock($0)) }

    private func menu(info: ExerciseInfo?, tracking: Tracking) -> some View {
        Button {
            var main: [MenuItem] = [.action("Replace exercise", icon: "arrow.triangle.2.circlepath",
                                            subtitle: "See similar ones first") { onAction(.replace) }]
            if entry.supersetGroup == nil {
                main.append(.action("Superset with…", icon: "link") { onAction(.superset) })
            } else {
                main.append(.action("Add to superset…", icon: "link") { onAction(.superset) })
                main.append(.action("Remove from superset", icon: "link.badge.plus") { onAction(.removeFromSuperset) })
            }
            main.append(.action("Reorder exercises", icon: "arrow.up.arrow.down") { onAction(.reorder) })
            var tools: [MenuItem] = []
            if tracking == .weightReps {
                tools.append(.action("Warm-up sets", icon: "flame", subtitle: "Build up to your working weight") { onAction(.warmups) })
                if info?.equipment == "barbell" || info?.equipment == "plate" {
                    tools.append(.action("Plate calculator", icon: "circle.grid.2x1", subtitle: "What to load on each side") { onAction(.plates) })
                }
            }
            let remove: [MenuItem] = [.action("Remove exercise", icon: "trash", destructive: true) { onAction(.remove) }]
            overlay.menu(catalog.name(entry.exerciseID), subtitle: info.map { "\($0.muscleName), \($0.equipmentName.lowercased())" },
                         [main, tools, remove].filter { !$0.isEmpty })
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

    // MARK: Next-weight suggestion

    private func suggestion(info: ExerciseInfo?, tracking: Tracking) -> Suggestion? {
        let working = previous.filter { $0.kind != .warmup }.map {
            SetSample(weight: $0.weight ?? 0, reps: $0.reps ?? 0, rpe: $0.rpe, isFailure: $0.kind == .failure)
        }
        return Progression.suggest(last: working, tracking: tracking, equipment: info?.equipment ?? "other", unit: unit)
    }

    /// Unticked working sets the suggestion would fill.
    private var openWorkingSets: [WorkoutSet] {
        entry.orderedSets.filter { !$0.completed && $0.kind == .normal }
    }

    private func isApplied(_ s: Suggestion) -> Bool {
        let open = openWorkingSets
        return open.isEmpty || open.allSatisfy { $0.reps == s.reps && (s.weight == nil || abs(($0.weight ?? -1) - s.weight!) < 0.01) }
    }

    private func apply(_ s: Suggestion) {
        for set in openWorkingSets {
            if let weight = s.weight { set.weight = weight }
            set.reps = s.reps
        }
    }

    /// Ticks or unticks a set, and celebrates when it's a record.
    private func toggle(_ set: WorkoutSet, _ prev: WorkoutSet?, tracking: Tracking) {
        let wasDone = set.completed
        onToggle(set, prev)
        if wasDone { Haptics.select() }   // unticking
        if set.completed, editor.isLive, Self.isRecord(set, tracking: tracking, best: best) {
            Haptics.record()
            overlay.toast("New record: \(catalog.name(entry.exerciseID)), \(SetText.describe(set, tracking: tracking, unit: unit))",
                          icon: "trophy.fill", silent: true)
        }
    }

    /// Beats every earlier session of this exercise. Needs some history, so a first try isn't a "record".
    static func isRecord(_ set: WorkoutSet, tracking: Tracking, best: ExerciseRecords?) -> Bool {
        guard set.completed, set.kind != .warmup, let best else { return false }
        switch tracking {
        case .weightReps, .weightedReps:
            if let e1rm = set.estimatedOneRepMax, let old = best.bestOneRepMax, e1rm > old + 0.01 { return true }
            if let w = set.weight, w > 0, let old = best.heaviest, w > old + 0.01 { return true }
            return false
        case .reps, .assistedReps:
            guard let reps = set.reps, let old = best.mostReps else { return false }
            return reps > old
        case .duration:
            guard let s = set.seconds, let old = best.longestHold else { return false }
            return s > old
        case .distanceDuration:
            guard let d = set.distance, let old = best.longestDistance else { return false }
            return d > old
        }
    }

    /// Last session's set to compare with: the n-th warm-up against the n-th warm-up,
    /// the n-th working set against the n-th working set.
    /// The previous set matching `set` as the entry is now, for closures that run after the row was rendered (a set above
    /// may have been deleted since).
    static func currentPrevious(for set: WorkoutSet, in entry: WorkoutExercise, previous: [WorkoutSet]) -> WorkoutSet? {
        let sets = entry.orderedSets
        guard let index = sets.firstIndex(of: set) else { return nil }
        return matchingPrevious(for: index, in: sets, previous: previous)
    }

    static func matchingPrevious(for index: Int, in sets: [WorkoutSet], previous: [WorkoutSet]) -> WorkoutSet? {
        let isWarmup = sets[index].kind == .warmup
        let position = sets.prefix(index).filter { ($0.kind == .warmup) == isWarmup }.count
        let candidates = previous.filter { ($0.kind == .warmup) == isWarmup }
        return candidates.indices.contains(position) ? candidates[position] : nil
    }

    /// Normal sets are numbered 1, 2, 3…; other kinds show their letter.
    private func number(of set: WorkoutSet, in sets: [WorkoutSet]) -> Int {
        sets.prefix { $0 != set }.filter { $0.kind != .warmup }.count + 1
    }
}

/// "Try 82.5 kg × 5" with the reason and an Apply button.
struct SuggestionRow: View {
    let suggestion: Suggestion
    let applied: Bool
    let onApply: () -> Void

    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 22)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(suggestion.reason).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(action: onApply) {
                Text(applied ? "Applied" : "Apply")
                    .font(.system(size: TypeScale.size(13), weight: .bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .foregroundStyle(applied ? Theme.ash : Theme.ink)
                    .background(applied ? Theme.steel : Theme.chalk, in: Capsule())
                    .minimumHitTarget(width: false)
            }
            .buttonStyle(.pressable)
            .disabled(applied)
        }
        .padding(.vertical, 2)
    }

    private var title: String {
        let reps = "\(suggestion.reps) rep\(suggestion.reps == 1 ? "" : "s")"
        switch suggestion.kind {
        case .increase: return "Try \(unit.format(suggestion.weight ?? 0)) × \(suggestion.reps)"
        case .repeatWeight: return suggestion.weight.map { "Repeat \(unit.format($0)) × \(suggestion.reps)" } ?? "Aim for \(reps)"
        case .addRep: return "Aim for \(reps)"
        }
    }

    private var icon: String {
        switch suggestion.kind {
        case .increase, .addRep: "arrow.up.circle.fill"
        case .repeatWeight: "equal.circle.fill"
        }
    }

    private var tint: Color { suggestion.kind == .repeatWeight ? Theme.ash : Theme.signalText }
}

// MARK: Supersets

enum SupersetStyle {
    /// Plate colours in order: A red, B blue, C yellow, D green.
    static let palette: [Color] = [Theme.Plate.red, Theme.Plate.blue, Theme.Plate.yellow, Theme.Plate.green]

    static func color(_ letter: String) -> Color {
        let i = Int((letter.unicodeScalars.first?.value ?? 65) - 65)
        return palette[((i % palette.count) + palette.count) % palette.count]
    }
}

struct SupersetTag: View {
    let letter: String

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(SupersetStyle.color(letter)).frame(width: 7, height: 7)
            Text("Superset \(letter)")
        }
        .font(.system(size: TypeScale.size(12), weight: .bold))
        .foregroundStyle(Theme.chalk)   // plate colours are too light for text; the dot carries the colour
    }
}

/// Card background with a plate-coloured edge on the left for superset members.
struct SupersetRowBackground: View {
    let letter: String?

    var body: some View {
        Theme.iron.overlay(alignment: .leading) {
            if let letter {
                SupersetStyle.color(letter).frame(width: 4)
            }
        }
    }
}

struct SupersetPickerView: View {
    let entry: WorkoutExercise
    let editor: WorkoutEditor

    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            let others = editor.workout.orderedExercises.filter {
                $0 != entry && (entry.supersetGroup == nil || $0.supersetGroup != entry.supersetGroup)
            }
            List {
                if others.isEmpty {
                    Text("Add another exercise to the workout first.").foregroundStyle(.secondary)
                }
                ForEach(others) { other in
                    Button {
                        withAnimation { editor.superset(entry, with: other) }
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            ExerciseThumbnail(info: catalog[other.exerciseID], size: 40)
                            Text(catalog.name(other.exerciseID)).foregroundStyle(.primary)
                        }
                    }
                }
            }
            .navigationTitle("Superset \(catalog.name(entry.exerciseID)) With")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

struct ReorderExercisesView: View {
    let editor: WorkoutEditor

    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [WorkoutExercise] = []

    var body: some View {
        NavigationStack {
            List {
                ForEach(entries) { entry in
                    HStack(spacing: 12) {
                        ExerciseThumbnail(info: catalog[entry.exerciseID], size: 36)
                        Text(catalog.name(entry.exerciseID))
                    }
                }
                .onMove { entries.move(fromOffsets: $0, toOffset: $1) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder Exercises")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        withAnimation { editor.reorder(entries) }
                        dismiss()
                    }
                    .bold()
                }
            }
            .onAppear { entries = editor.workout.orderedExercises }
        }
    }
}

// MARK: Set table

/// Set table column widths. They grow with the text size so values like "102.5" still fit; from xxLarge text up, the
/// Previous column moves to its own line under the fields to make room (the row has to fit a 375 pt screen).
enum SetTable {
    /// Text-size growth: 1 at the default size, about 3 at the largest accessibility size.
    static var growth: CGFloat { TypeScale.size(17) / 17 }
    /// Previous gets its own line.
    static var stacked: Bool { growth > 1.2 }
    /// `base` is the width at the default text size.
    static func width(_ base: CGFloat) -> CGFloat { (base * min(growth, stacked ? 1.6 : 1.2)).rounded() }
}

struct SetHeaderRow: View {
    let tracking: Tracking
    let unit: WeightUnit
    var showRPE = false
    /// Routine editor: no previous values or tick column.
    var planning = false

    var body: some View {
        HStack(spacing: 6) {
            Text("Set").frame(width: 32)
            if SetTable.stacked && !planning {
                Spacer(minLength: 0)
            } else {
                Text(planning ? "Target" : "Previous").frame(maxWidth: .infinity)
            }
            let columns = SetColumns(tracking: tracking, unit: unit)
            Text(columns.first).frame(width: SetTable.width(columns.second == nil ? 70 : 60))
            if let second = columns.second {
                Text(second).frame(width: SetTable.width(50))
            }
            if showRPE && !planning {
                Text("RPE").frame(width: SetTable.width(40))
            }
            Image(systemName: "checkmark").frame(width: 40).opacity(planning ? 0 : 1)
        }
        .font(.system(size: TypeScale.size(12), weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .foregroundStyle(Theme.ash)
    }
}

/// Column titles for each way of tracking a set.
struct SetColumns {
    let first: String
    let second: String?

    init(tracking: Tracking, unit: WeightUnit) {
        let weight = unit.rawValue
        switch tracking {
        case .weightReps: first = weight; second = "Reps"
        case .weightedReps: first = "+\(weight)"; second = "Reps"
        case .assistedReps: first = "−\(weight)"; second = "Reps"
        case .reps: first = "Reps"; second = nil
        case .duration: first = "Sec"; second = nil
        case .distanceDuration: first = unit.distanceUnit; second = "Min"
        }
    }
}

struct SetRow: View {
    @Bindable var set: WorkoutSet
    let number: Int
    let tracking: Tracking
    let previous: WorkoutSet?
    var showRPE = false
    var slot: KeypadSlot?
    var isRecord = false
    /// While resting after this set: when the rest ends. Shows the countdown under the row.
    var restEnd: Date? = nil
    let onToggle: () -> Void

    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.overlay) private var overlay

    var body: some View {
        VStack(spacing: 10) {
        HStack(spacing: 6) {
            kindMenu.frame(width: 32)

            if SetTable.stacked {
                Spacer(minLength: 0)
            } else {
                previousButton(stacked: false)
            }

            SetFields(set: set, tracking: tracking, previous: previous, completed: set.completed, slot: slot)

            if showRPE {
                RPEMenu(rpe: $set.rpe).frame(width: SetTable.width(40))
            }

            TickButton(done: set.completed, number: number, action: onToggle)
        }
        if SetTable.stacked, previous != nil || isRecord {
            previousButton(stacked: true)
        }
        if let restEnd, set.completed {
            InlineRestBar(end: restEnd)
                .transition(reduceMotion ? .opacity
                            : .asymmetric(insertion: .scale(scale: 0.4, anchor: .leading).combined(with: .opacity),
                                          removal: .opacity))
        }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.78), value: restEnd)
        .listRowBackground(
            ZStack(alignment: .leading) {
                Theme.iron
                // Ticking wipes a chalk wash across the row from the left.
                Theme.chalk.opacity(0.09)
                    .scaleEffect(x: set.completed ? 1 : 0, anchor: .leading)
            }
            .animation(Motion.response(reduceMotion), value: set.completed)
        )
    }

    /// Last session's set for this row; tapping copies it in. Inline as a column, or on its own line at large text sizes.
    private func previousButton(stacked: Bool) -> some View {
        Button {
            guard let previous else { return }
            set.weight = previous.weight
            set.reps = previous.reps
            set.seconds = previous.seconds
            set.distance = previous.distance
        } label: {
            ZStack {
                if isRecord {
                    Label("Record", systemImage: "trophy.fill")
                        .font(.system(size: TypeScale.size(12), weight: .heavy))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 9)
                        .frame(minHeight: 24)
                        .background(Theme.signal, in: Capsule())
                        .transition(Motion.transition(.scale(scale: 0.6).combined(with: .opacity), reduceMotion: reduceMotion))
                } else {
                    Text(previous.map { (stacked ? "Previous: " : "") + SetText.describe($0, tracking: tracking, unit: unit) } ?? "–")
                        .font(.system(size: TypeScale.size(14)).monospacedDigit())
                        .foregroundStyle(Theme.ash)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
            .frame(maxWidth: .infinity, alignment: stacked ? .leading : .center)
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.35, dampingFraction: 0.6), value: isRecord)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(previousLabel)
        .accessibilityHint(previous == nil ? "" : "Copies it into this set")
    }

    /// What VoiceOver reads for the Previous column, including a record.
    private var previousLabel: String {
        let last = previous.map { "Previous: \(SetText.describe($0, tracking: tracking, unit: unit))" } ?? "No previous set"
        return isRecord ? "Personal record. \(last)" : last
    }

    private var kindMenu: some View {
        Button {
            overlay.choose("Set \(number)", subtitle: "What kind of set is this?", options: SetKind.choices,
                           selected: set.kind, layout: .grid(columns: 2)) { kind in
                withAnimation(Motion.snappy) { set.kind = kind }
            }
        } label: {
            Text(set.kind.badge ?? "\(number)")
                .font(.number(15, .bold))
                .foregroundStyle(SetText.color(set.kind))
                .frame(width: 30, height: 34)
                .background(set.completed ? Color.clear : Theme.steel.opacity(0.6),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .minimumHitTarget(width: false)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Set \(number), \(set.kind.label)")
        .accessibilityHint("Changes the set type")
    }
}

/// Under the set you just ticked: the rest countdown as a bar that drains to the left (as in Strong's logger).
/// Tap it for the full rest stage.
struct InlineRestBar: View {
    let end: Date
    @Environment(WorkoutSession.self) private var session
    @Environment(\.overlay) private var overlay
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            overlay.present { RestStage() }
        } label: {
            // Ticks once a second, on the same beat as the countdown text; each tick slides the bar to where it will be
            // a second later, so it moves smoothly without redrawing continuously.
            TimelineView(.periodic(from: RestProgress.tickStart(end: end, now: .now), by: 1)) { context in
                // Animated: aim for where the bar will be a second on. Reduce Motion: step to where it is now.
                let fraction = RestProgress.fraction(end: end, total: session.restTotal,
                                                     at: reduceMotion ? context.date : context.date.addingTimeInterval(1))
                let label = HStack(spacing: 6) {
                    Image(systemName: "timer").font(.system(size: 13, weight: .bold))
                    Text(timerInterval: end.countdownRange(), countsDown: true).monospacedDigit()
                }
                .font(.system(size: TypeScale.size(14), weight: .bold))
                GeometryReader { geo in
                    let width = max(geo.size.height, geo.size.width * fraction)
                    ZStack {
                        Capsule().fill(Theme.signal.opacity(0.16))
                        label.foregroundStyle(Theme.chalk)
                        // The filled part, with the time drawn in ink so it stays readable where the bar covers it.
                        ZStack {
                            Capsule().fill(Theme.signal)
                            label.foregroundStyle(Theme.ink)
                        }
                        .mask(alignment: .leading) { Capsule().frame(width: width) }
                        .animation(reduceMotion ? nil : .linear(duration: 1), value: fraction)
                    }
                }
                .frame(minHeight: 32)
                // The bar stays 32 pt tall; the tappable area is 44.
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rest timer")
        .accessibilityValue(Text(timerInterval: end.countdownRange(), countsDown: true))
        .accessibilityHint("Shows the full rest timer")
    }
}

/// The tick at the end of a set row: steel when open, chalk when done, with a bounce and a haptic.
struct TickButton: View {
    let done: Bool
    var number: Int? = nil
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(done ? Theme.chalk : Theme.steel)
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(done ? Theme.ink : Theme.ash)
                    .symbolEffect(.bounce.up.byLayer, options: .speed(1.6), value: reduceMotion ? false : done)
            }
            .frame(width: 44, height: 34)
            .scaleEffect(done ? 1 : 0.94)
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.28, dampingFraction: 0.55), value: done)
            .minimumHitTarget(width: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(number.map { "Set \($0) done" } ?? "Set done")
        .accessibilityValue(done ? "Done" : "Not done")
        .accessibilityAddTraits(.isToggle)
    }
}

/// The one or two number fields of a set, depending on how the exercise is tracked.
struct SetFields: View {
    @Bindable var set: WorkoutSet
    let tracking: Tracking
    let previous: WorkoutSet?
    var completed = false
    var slot: KeypadSlot?

    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg

    var body: some View {
        fields.environment(\.setCompleted, completed)
    }

    private func meta(_ column: Int, _ unitLabel: String, step: Double,
                      previousValue: @escaping (WorkoutSet) -> Double?) -> KeypadMeta? {
        slot?.meta(set, column: column, unit: unitLabel, step: step, previousValue: previousValue)
    }

    private var weightStep: Double { WeightStep.step(equipment: slot?.equipment, unit: unit) }

    @ViewBuilder
    private var fields: some View {
        switch tracking {
        case .weightReps, .weightedReps, .assistedReps:
            NumberField(value: Binding(get: { set.weight.map(unit.fromKg) }, set: { set.weight = $0.map(unit.toKg) }),
                        placeholder: previous?.weight.map { EditableNumber.format(unit.fromKg($0)) } ?? "0", decimals: true,
                        keypad: meta(0, unit.rawValue, step: weightStep) { $0.weight.map(unit.fromKg) })
                .frame(width: SetTable.width(60))
            NumberField(value: intBinding(\.reps), placeholder: previous?.reps.map(String.init) ?? "0", decimals: false,
                        keypad: meta(1, "reps", step: 1) { $0.reps.map(Double.init) })
                .frame(width: SetTable.width(50))
        case .reps:
            NumberField(value: intBinding(\.reps), placeholder: previous?.reps.map(String.init) ?? "0", decimals: false,
                        keypad: meta(0, "reps", step: 1) { $0.reps.map(Double.init) })
                .frame(width: SetTable.width(70))
        case .duration:
            NumberField(value: intBinding(\.seconds), placeholder: previous?.seconds.map(String.init) ?? "0", decimals: false,
                        keypad: meta(0, "sec", step: 5) { $0.seconds.map(Double.init) })
                .frame(width: SetTable.width(70))
        case .distanceDuration:
            NumberField(value: Binding(get: { set.distance.map(unit.fromMetres) }, set: { set.distance = $0.map(unit.toMetres) }),
                        placeholder: previous?.distance.map { EditableNumber.format(unit.fromMetres($0)) } ?? "0", decimals: true,
                        keypad: meta(0, unit.distanceUnit, step: 0.5) { $0.distance.map(unit.fromMetres) })
                .frame(width: SetTable.width(60))
            NumberField(value: Binding(get: { set.seconds.map { Double($0) / 60 } }, set: { set.seconds = $0.map { Int(($0 * 60).rounded()) } }),
                        placeholder: previous?.seconds.map { EditableNumber.format(Double($0) / 60) } ?? "0", decimals: true,
                        keypad: meta(1, "min", step: 1) { $0.seconds.map { Double($0) / 60 } })
                .frame(width: SetTable.width(50))
        }
    }

    private func intBinding(_ key: ReferenceWritableKeyPath<WorkoutSet, Int?>) -> Binding<Double?> {
        Binding(get: { set[keyPath: key].map(Double.init) }, set: { set[keyPath: key] = $0.map { Int($0.rounded()) } })
    }
}

/// RPE 6–10 in half steps, or none.
struct RPEMenu: View {
    @Binding var rpe: Double?
    @Environment(\.overlay) private var overlay

    static let values: [Double] = [6, 6.5, 7, 7.5, 8, 8.5, 9, 9.5, 10]

    static let choices: [Choice<Double?>] = values.reversed().map { Choice(Optional($0), WeightUnit.format($0), detail: meaning($0)) }
        + [Choice(nil, "–", detail: "None")]

    var body: some View {
        Button {
            overlay.choose("How hard was it?", subtitle: "RPE: 10 means nothing left in the tank.", options: Self.choices,
                           selected: rpe, layout: .grid(columns: 3)) { rpe = $0 }
        } label: {
            Text(rpe.map { WeightUnit.format($0) } ?? "–")
                .font(.number(15, .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(Theme.steel.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .foregroundStyle(rpe == nil ? Theme.ash : Theme.chalk)
                .minimumHitTarget(width: false)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(rpe.map { "RPE \(WeightUnit.format($0))" } ?? "Set RPE")
    }

    static func meaning(_ value: Double) -> String {
        switch value {
        case 10: "max effort"
        case 9.5: "maybe 1 more"
        case 9: "1 rep left"
        case 8.5: "1–2 left"
        case 8: "2 left"
        case 7.5: "2–3 left"
        case 7: "3 left"
        default: "4+ left"
        }
    }
}

/// Number entry that keeps what you type (so "62." survives) and writes the parsed value live.
/// Typing into a filled field replaces the number, like Hevy and Strong.
struct NumberField: View {
    @Binding var value: Double?
    let placeholder: String
    let decimals: Bool
    /// When set and the logger's keypad is available, the field uses the keypad instead of the system keyboard.
    var keypad: KeypadMeta?

    @Environment(\.keypad) private var keypadController
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        // The logger's keypad is a custom panel VoiceOver can't type into, so with VoiceOver on every field is
        // a real text field (system keyboard, braille and dictation all work).
        if let keypadController, let keypad, !voiceOver {
            KeypadNumberField(value: $value, placeholder: placeholder, decimals: decimals, meta: keypad, controller: keypadController)
        } else {
            SystemNumberField(value: $value, placeholder: placeholder, decimals: decimals,
                              name: keypad.map { "Set \(($0.position().dropFirst().first ?? 0) + 1), \($0.unit)" })
        }
    }
}

/// A number field that opens the logger's keypad.
private struct KeypadNumberField: View {
    @Binding var value: Double?
    let placeholder: String
    let decimals: Bool
    let meta: KeypadMeta
    let controller: KeypadController

    @Environment(\.setCompleted) private var completed

    var body: some View {
        let active = controller.activeID == meta.id
        let shown = active ? (controller.text.isEmpty ? nil : controller.text) : value.map { controller.format($0) }
        Button {
            controller.focus(field)
        } label: {
            Text(shown ?? placeholder)
                .font(.number(17, .semibold))
                .foregroundStyle(shown == nil ? Theme.ash.opacity(0.7) : Theme.chalk)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                .frame(maxWidth: .infinity)
                .frame(minHeight: 34)
                .background(active ? Theme.steel : completed ? Color.clear : Theme.steel.opacity(0.6),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Theme.signal.opacity(active ? 1 : 0), lineWidth: 2))
                .animation(Motion.snappy, value: active)
                .minimumHitTarget(width: false)
        }
        .buttonStyle(.plain)
        .onAppear { controller.register(field) }
        .onChange(of: meta.position()) { controller.register(field) }
        .onChange(of: placeholder) { controller.register(field) }
        .onChange(of: meta.refreshKey) { controller.register(field) }
        .onChange(of: meta.title) { controller.register(field) }
        .onDisappear { controller.unregister(meta.id) }
        .accessibilityLabel("Set \((meta.position().dropFirst().first ?? 0) + 1), \(meta.unit)")
        .accessibilityValue(shown ?? "empty")
        .accessibilityHint("Opens the number pad")
        // Switch Control and Full Keyboard Access can step the value without the pad.
        .accessibilityAdjustableAction { direction in
            let current = value ?? field.placeholder() ?? 0
            switch direction {
            case .increment: value = current + meta.step
            case .decrement: value = max(0, current - meta.step)
            @unknown default: break
            }
        }
    }

    private var field: KeypadController.Field {
        KeypadController.Field(id: meta.id, position: meta.position, scrollID: meta.scrollID, title: meta.title, unit: meta.unit,
                               decimals: decimals, step: meta.step, value: $value,
                               placeholder: meta.placeholderValue ?? { EditableNumber.parse(placeholder) },
                               complete: meta.complete, isCompleted: meta.isCompleted, isAlive: meta.isAlive)
    }
}

/// Number entry with the system keyboard, for places without the keypad.
struct SystemNumberField: View {
    @Binding var value: Double?
    let placeholder: String
    let decimals: Bool
    /// What VoiceOver calls the field, e.g. "Set 2, kg".
    var name: String? = nil

    @State private var text = ""
    /// What the field showed before the user started editing it.
    @State private var committed = ""
    /// Set while the next edit should replace `committed` rather than add to it.
    @State private var replacing: String?
    @FocusState private var focused: Bool
    @Environment(\.setCompleted) private var completed

    /// Steel while open, clear once the set is ticked so the numbers read as logged.
    private var fill: Color {
        if focused { return Theme.steel }
        return completed ? .clear : Theme.steel.opacity(0.6)
    }

    var body: some View {
        TextField(placeholder, text: $text)
            .keyboardType(decimals ? .decimalPad : .numberPad)
            .accessibilityLabel(name ?? placeholder)
            .multilineTextAlignment(.center)
            .font(.number(17, .semibold))
            .foregroundStyle(Theme.chalk)
            .frame(minHeight: 34)
            .background(fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.chalk.opacity(focused ? 0.5 : 0), lineWidth: 1.5))
            .animation(Motion.snappy, value: focused)
            .animation(Motion.snappy, value: completed)
            .minimumHitTarget(width: false)
            .onTapGesture { focused = true }
            .focused($focused)
            .onAppear {
                text = Self.format(value)
                committed = text
            }
            .onChange(of: focused) { _, isFocused in
                guard isFocused else {
                    committed = text
                    replacing = nil
                    return
                }
                if !committed.isEmpty, text.count > committed.count, text.hasPrefix(committed) {
                    // Keystrokes arrived before the focus did: they were meant to replace the old number.
                    replacing = nil
                    text = String(text.dropFirst(committed.count))
                } else if !text.isEmpty, text == committed {
                    // Select the old number so it's clear typing will replace it.
                    replacing = text
                    DispatchQueue.main.async {
                        UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
                    }
                } else {
                    replacing = nil
                }
            }
            .onChange(of: text) { _, new in
                if let old = replacing {
                    replacing = nil
                    // Typed before the selection took effect: keep only what was typed.
                    if new.count > old.count, new.hasPrefix(old) {
                        text = String(new.dropFirst(old.count))
                        return
                    }
                }
                let parsed = EditableNumber.parse(new)
                if parsed != value { value = parsed }
            }
            .onChange(of: value) { _, new in
                guard !focused else {
                    if EditableNumber.parse(text) != new { text = Self.format(new) }
                    return
                }
                // Changed from outside (Apply, previous values): show it and treat it as the starting value.
                // If the field already shows it, the change came from typing here, so leave `committed` alone.
                guard EditableNumber.parse(text) != new else { return }
                text = Self.format(new)
                committed = text
            }
    }

    static func format(_ value: Double?) -> String {
        value.map { EditableNumber.format($0) } ?? ""
    }
}

/// Countdown shown at the bottom of the logger while resting: a draining ring, the time, and controls.
struct RestTimerBar: View {
    @Environment(WorkoutSession.self) private var session
    @Environment(\.overlay) private var overlay
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let end = session.restEnd {
            HStack(spacing: 14) {
                Button {
                    overlay.present { RestStage() }
                } label: {
                    HStack(spacing: 14) {
                        ring(end: end)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(timerInterval: end.countdownRange(), countsDown: true)
                                .font(.number(26, .heavy))
                                .foregroundStyle(Theme.chalk)
                            Text("Rest").font(.system(size: TypeScale.size(12), weight: .semibold)).foregroundStyle(Theme.ash)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityHint("Shows what's next")
                Spacer(minLength: 4)
                RestStepButton(label: "−15") { session.adjustRest(by: -15) }
                    .accessibilityLabel("15 seconds less")
                RestStepButton(label: "+15") { session.adjustRest(by: 15) }
                    .accessibilityLabel("15 seconds more")
                Button("Skip") { session.skipRest() }
                    .font(.system(size: TypeScale.size(15), weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 58, height: 44)
                    .background(Theme.chalk, in: Capsule())
                    .buttonStyle(.pressable)
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 10)
            .glassEffect(.regular.tint(Theme.iron.opacity(0.88)), in: Capsule())
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
    }
}

extension RestTimerBar {
    private func ring(end: Date) -> some View {
        TimelineView(.periodic(from: RestProgress.tickStart(end: end, now: .now), by: 1)) { context in
            let fraction = RestProgress.fraction(end: end, total: session.restTotal,
                                                 at: reduceMotion ? context.date : context.date.addingTimeInterval(1))
            ZStack {
                Circle().stroke(Theme.steel, lineWidth: 5)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(Theme.signal, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .linear(duration: 1), value: fraction)
            }
            .frame(width: 42, height: 42)
        }
        .accessibilityHidden(true)
    }
}

/// Rest, full size: the next exercise performs on the stage behind a big countdown.
struct RestStage: View {
    @Environment(WorkoutSession.self) private var session
    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.overlay) private var overlay
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg

    var body: some View {
        let next = session.upNext
        let info = next.flatMap { catalog[$0.entry.exerciseID] }
        VStack(spacing: 14) {
            Stage(info: info, height: 250) {
                VStack(alignment: .leading, spacing: 4) {
                    if let end = session.restEnd {
                        Text(timerInterval: end.countdownRange(), countsDown: true)
                            .font(.number(56, .heavy))
                            .foregroundStyle(Theme.chalk)
                    } else {
                        Text("Go").font(.number(56, .heavy)).foregroundStyle(Theme.signal)
                    }
                    if let next {
                        Text("Up next").font(.system(size: TypeScale.size(14), weight: .semibold)).foregroundStyle(Theme.signalText)
                            .padding(.top, 4)
                        Text(catalog.name(next.entry.exerciseID)).font(.display(22, .heavy)).foregroundStyle(Theme.chalk)
                        Text(target(next.set, number: next.number, tracking: info?.tracking ?? .weightReps))
                            .font(.system(size: TypeScale.size(15)).monospacedDigit()).foregroundStyle(Theme.ash)
                    } else {
                        Text("Every set is done. Finish when you're ready.").font(.system(size: TypeScale.size(15))).foregroundStyle(Theme.ash)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }

            HStack(spacing: 10) {
                Button("−15 s") { session.adjustRest(by: -15) }.buttonStyle(.secondary)
                Button("+15 s") { session.adjustRest(by: 15) }.buttonStyle(.secondary)
                Button(session.restEnd == nil ? "Close" : "Skip rest") {
                    session.skipRest()
                    overlay.dismiss()
                }
                .buttonStyle(.primary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .onChange(of: session.restEnd == nil) { _, ended in
            _ = ended   // WorkoutSession plays the rest-over haptic
        }
    }

    private func target(_ set: WorkoutSet, number: Int, tracking: Tracking) -> String {
        let label = set.kind == .normal ? "Set \(number)" : set.kind.label
        let hasValues = set.weight != nil || set.reps != nil || set.seconds != nil || set.distance != nil
        return hasValues ? "\(label), \(SetText.describe(set, tracking: tracking, unit: unit))" : label
    }
}

private struct RestStepButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: TypeScale.size(14), weight: .bold).monospacedDigit())
                .foregroundStyle(Theme.chalk)
                .frame(width: 46, height: 44)
                .background(Theme.steel, in: Capsule())
        }
        .buttonStyle(.pressable)
    }
}

extension EnvironmentValues {
    /// Whether the set the fields belong to is ticked.
    @Entry var setCompleted = false
}
