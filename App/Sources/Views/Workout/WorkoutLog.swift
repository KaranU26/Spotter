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
    @ViewBuilder var header: Header
    @ViewBuilder var footer: Footer

    @Environment(ExerciseCatalog.self) private var catalog
    @State private var previous: [String: [WorkoutSet]] = [:]
    @State private var showPicker = false
    @State private var replacing: WorkoutExercise?
    @State private var pairing: WorkoutExercise?
    @State private var reordering = false
    @State private var warmingUp: WorkoutExercise?
    @State private var plates: WorkoutExercise?

    var body: some View {
        let workout = editor.workout
        let entries = workout.orderedExercises
        let letters = Superset.letters(for: entries.map(\.supersetGroup))
        List {
            header

            ForEach(entries) { entry in
                ExerciseLogSection(entry: entry, previous: previous[entry.exerciseID] ?? [], editor: editor,
                                   supersetLetter: entry.supersetGroup.flatMap { letters[$0] },
                                   onToggle: { set, prev in onToggle(set, entry, prev) },
                                   onAction: { handle($0, entry) })
            }

            Section {
                Button {
                    showPicker = true
                } label: {
                    Label("Add Exercise", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                        .font(.headline)
                }
                .buttonStyle(.borderedProminent)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .controlSize(.large)
                footer
            }
        }
        .listSectionSpacing(14)
        .scrollDismissesKeyboard(.interactively)
        .navigationDestination(for: ExerciseInfo.self) { ExerciseDetailView(info: $0) }
        .task(id: workout.exercises.map(\.exerciseID)) {
            for id in Set(workout.exercises.map(\.exerciseID)) where previous[id] == nil {
                previous[id] = Stats.previousSets(of: id, before: workout.startedAt, in: editor.context)
            }
        }
        .sheet(isPresented: $showPicker) {
            ExercisePickerView { editor.add($0) }
        }
        .sheet(item: $replacing) { entry in
            ExercisePickerView(title: "Replace Exercise", allowsMultiple: false) { picked in
                if let info = picked.first { editor.replace(entry, with: info) }
            }
        }
        .sheet(item: $pairing) { entry in
            SupersetPickerView(entry: entry, editor: editor)
        }
        .sheet(isPresented: $reordering) {
            ReorderExercisesView(editor: editor)
        }
        .sheet(item: $warmingUp) { entry in
            WarmupView(entry: entry, editor: editor, previous: previous[entry.exerciseID] ?? [])
        }
        .sheet(item: $plates) { entry in
            PlateCalculatorView(targetKg: Self.plateTarget(entry, previous: previous[entry.exerciseID] ?? []))
        }
    }

    private func handle(_ action: ExerciseAction, _ entry: WorkoutExercise) {
        switch action {
        case .replace: replacing = entry
        case .superset: pairing = entry
        case .removeFromSuperset: withAnimation { editor.removeFromSuperset(entry) }
        case .reorder: reordering = true
        case .warmups: warmingUp = entry
        case .plates: plates = entry
        case .remove: withAnimation { editor.remove(entry) }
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
    let editor: WorkoutEditor
    let supersetLetter: String?
    let onToggle: (WorkoutSet, WorkoutSet?) -> Void
    let onAction: (ExerciseAction) -> Void

    @Environment(ExerciseCatalog.self) private var catalog
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @AppStorage("rpeEnabled") private var rpeEnabled = false

    static let restOptions = [0, 30, 45, 60, 90, 120, 150, 180, 240, 300]

    var body: some View {
        let info = catalog[entry.exerciseID]
        let tracking = info?.tracking ?? .weightReps
        Section {
            HStack(spacing: 12) {
                NavigationLink(value: info) {
                    HStack(spacing: 12) {
                        ExerciseThumbnail(info: info, size: 44)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(catalog.name(entry.exerciseID))
                                .font(.headline)
                                .foregroundStyle(Theme.accent)
                                .multilineTextAlignment(.leading)
                            if let supersetLetter {
                                SupersetTag(letter: supersetLetter)
                            }
                        }
                    }
                }
                .disabled(info == nil)
                Spacer()
                menu(info: info, tracking: tracking)
            }
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            .listRowBackground(SupersetRowBackground(letter: supersetLetter))

            TextField("Add notes", text: $entry.notes, axis: .vertical)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if editor.isLive, let suggestion = suggestion(info: info, tracking: tracking) {
                SuggestionRow(suggestion: suggestion, applied: isApplied(suggestion)) {
                    withAnimation { apply(suggestion) }
                }
            }

            if editor.isLive {
                Menu {
                    Picker("Rest timer", selection: $entry.restSeconds) {
                        ForEach(Self.restOptions, id: \.self) { s in
                            Text(s == 0 ? "Off" : Durations.clock(s)).tag(s)
                        }
                    }
                } label: {
                    Label(restLabel, systemImage: "timer")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.accent)
                }
            }

            SetHeaderRow(tracking: tracking, unit: unit, showRPE: rpeEnabled)

            let sets = entry.orderedSets
            ForEach(Array(sets.enumerated()), id: \.element.persistentModelID) { index, set in
                let prev = Self.matchingPrevious(for: index, in: sets, previous: previous)
                SetRow(set: set, number: number(of: set, in: sets), tracking: tracking, previous: prev, showRPE: rpeEnabled) {
                    dismissKeyboard()
                    onToggle(set, prev)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        withAnimation { editor.remove(set, from: entry) }
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
            .onMove { from, to in editor.moveSets(in: entry, from: from, to: to) }

            Button {
                withAnimation { editor.addSet(to: entry) }
            } label: {
                Label("Add Set", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.secondary)
        }
    }

    private var restLabel: String {
        let time = entry.restSeconds == 0 ? "Off" : Durations.clock(entry.restSeconds)
        if supersetLetter != nil, !editor.isLastInSuperset(entry) { return "Rest timer: after superset" }
        return "Rest timer: \(time)"
    }

    private func menu(info: ExerciseInfo?, tracking: Tracking) -> some View {
        Menu {
            Button("Replace Exercise", systemImage: "arrow.triangle.2.circlepath") { onAction(.replace) }
            if entry.supersetGroup == nil {
                Button("Superset With…", systemImage: "link") { onAction(.superset) }
            } else {
                Button("Add to Superset…", systemImage: "link") { onAction(.superset) }
                Button("Remove From Superset", systemImage: "link.badge.plus") { onAction(.removeFromSuperset) }
            }
            Button("Reorder Exercises", systemImage: "arrow.up.arrow.down") { onAction(.reorder) }
            if tracking == .weightReps {
                Divider()
                Button("Warm-up Sets", systemImage: "flame") { onAction(.warmups) }
                if info?.equipment == "barbell" || info?.equipment == "plate" {
                    Button("Plate Calculator", systemImage: "circle.grid.2x1") { onAction(.plates) }
                }
            }
            Divider()
            Button("Remove Exercise", systemImage: "trash", role: .destructive) { onAction(.remove) }
        } label: {
            Image(systemName: "ellipsis")
                .font(.headline)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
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

    /// Last session's set to compare with: the n-th warm-up against the n-th warm-up,
    /// the n-th working set against the n-th working set.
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
            Button(applied ? "Applied" : "Apply", action: onApply)
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .tint(tint)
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

    private var tint: Color { suggestion.kind == .repeatWeight ? .orange : .green }
}

// MARK: Supersets

enum SupersetStyle {
    static let palette: [Color] = [.purple, .orange, .teal, .pink, .green, .yellow]

    static func color(_ letter: String) -> Color {
        let i = Int((letter.unicodeScalars.first?.value ?? 65) - 65)
        return palette[((i % palette.count) + palette.count) % palette.count]
    }
}

struct SupersetTag: View {
    let letter: String

    var body: some View {
        Label("Superset \(letter)", systemImage: "link")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(SupersetStyle.color(letter).opacity(0.2), in: Capsule())
            .foregroundStyle(SupersetStyle.color(letter))
    }
}

/// Card background with a coloured stripe on the left for superset members.
struct SupersetRowBackground: View {
    let letter: String?

    var body: some View {
        Theme.card.overlay(alignment: .leading) {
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
        .presentationDetents([.medium, .large])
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

struct SetHeaderRow: View {
    let tracking: Tracking
    let unit: WeightUnit
    var showRPE = false
    /// Routine editor: no previous values or tick column.
    var planning = false

    var body: some View {
        HStack(spacing: 6) {
            Text("SET").frame(width: 32)
            Text(planning ? "TARGET" : "PREVIOUS").frame(maxWidth: .infinity)
            let columns = SetColumns(tracking: tracking, unit: unit)
            Text(columns.first).frame(width: columns.second == nil ? 70 : 60)
            if let second = columns.second {
                Text(second).frame(width: 50)
            }
            if showRPE && !planning {
                Text("RPE").frame(width: 40)
            }
            Image(systemName: "checkmark").frame(width: 34).opacity(planning ? 0 : 1)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
    }
}

/// Column titles for each way of tracking a set.
struct SetColumns {
    let first: String
    let second: String?

    init(tracking: Tracking, unit: WeightUnit) {
        let weight = unit.rawValue.uppercased()
        switch tracking {
        case .weightReps: first = weight; second = "REPS"
        case .weightedReps: first = "+\(weight)"; second = "REPS"
        case .assistedReps: first = "−\(weight)"; second = "REPS"
        case .reps: first = "REPS"; second = nil
        case .duration: first = "SEC"; second = nil
        case .distanceDuration: first = unit.distanceUnit.uppercased(); second = "MIN"
        }
    }
}

struct SetRow: View {
    @Bindable var set: WorkoutSet
    let number: Int
    let tracking: Tracking
    let previous: WorkoutSet?
    var showRPE = false
    let onToggle: () -> Void

    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg

    var body: some View {
        HStack(spacing: 6) {
            kindMenu.frame(width: 32)

            Button {
                guard let previous else { return }
                set.weight = previous.weight
                set.reps = previous.reps
                set.seconds = previous.seconds
                set.distance = previous.distance
            } label: {
                Text(previous.map { SetText.describe($0, tracking: tracking, unit: unit) } ?? "–")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)

            SetFields(set: set, tracking: tracking, previous: previous)

            if showRPE {
                RPEMenu(rpe: $set.rpe).frame(width: 40)
            }

            Button(action: onToggle) {
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.bold))
                    .frame(width: 34, height: 30)
                    .background(set.completed ? Color.green : Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(set.completed ? .white : .secondary)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.success, trigger: set.completed)
        }
        .listRowBackground(set.completed ? Color.green.opacity(0.16) : Theme.card)
    }

    private var kindMenu: some View {
        Menu {
            Picker("Set type", selection: Binding(get: { set.kind }, set: { set.kind = $0 })) {
                ForEach(SetKind.allCases, id: \.self) { kind in
                    Text(kind.label).tag(kind)
                }
            }
        } label: {
            Text(set.kind.badge ?? "\(number)")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(SetText.color(set.kind))
                .frame(width: 30, height: 30)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

/// The one or two number fields of a set, depending on how the exercise is tracked.
struct SetFields: View {
    @Bindable var set: WorkoutSet
    let tracking: Tracking
    let previous: WorkoutSet?

    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg

    var body: some View {
        switch tracking {
        case .weightReps, .weightedReps, .assistedReps:
            NumberField(value: Binding(get: { set.weight.map(unit.fromKg) }, set: { set.weight = $0.map(unit.toKg) }),
                        placeholder: previous?.weight.map(unit.number) ?? "0", decimals: true)
                .frame(width: 60)
            NumberField(value: intBinding(\.reps), placeholder: previous?.reps.map(String.init) ?? "0", decimals: false)
                .frame(width: 50)
        case .reps:
            NumberField(value: intBinding(\.reps), placeholder: previous?.reps.map(String.init) ?? "0", decimals: false)
                .frame(width: 70)
        case .duration:
            NumberField(value: intBinding(\.seconds), placeholder: previous?.seconds.map(String.init) ?? "0", decimals: false)
                .frame(width: 70)
        case .distanceDuration:
            NumberField(value: Binding(get: { set.distance.map(unit.fromMetres) }, set: { set.distance = $0.map(unit.toMetres) }),
                        placeholder: previous?.distance.map { WeightUnit.format(unit.fromMetres($0)) } ?? "0", decimals: true)
                .frame(width: 60)
            NumberField(value: Binding(get: { set.seconds.map { Double($0) / 60 } }, set: { set.seconds = $0.map { Int(($0 * 60).rounded()) } }),
                        placeholder: previous?.seconds.map { WeightUnit.format(Double($0) / 60) } ?? "0", decimals: true)
                .frame(width: 50)
        }
    }

    private func intBinding(_ key: ReferenceWritableKeyPath<WorkoutSet, Int?>) -> Binding<Double?> {
        Binding(get: { set[keyPath: key].map(Double.init) }, set: { set[keyPath: key] = $0.map { Int($0.rounded()) } })
    }
}

/// RPE 6–10 in half steps, or none.
struct RPEMenu: View {
    @Binding var rpe: Double?

    static let values: [Double] = [6, 6.5, 7, 7.5, 8, 8.5, 9, 9.5, 10]

    var body: some View {
        Menu {
            Picker("RPE", selection: $rpe) {
                Text("None").tag(Double?.none)
                ForEach(Self.values, id: \.self) { value in
                    Text("\(WeightUnit.format(value))  \(Self.meaning(value))").tag(Double?.some(value))
                }
            }
        } label: {
            Text(rpe.map { WeightUnit.format($0) } ?? "–")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .frame(width: 40, height: 30)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(rpe == nil ? .secondary : .primary)
        }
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

    @State private var text = ""
    /// What the field showed before the user started editing it.
    @State private var committed = ""
    /// Set while the next edit should replace `committed` rather than add to it.
    @State private var replacing: String?
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .keyboardType(decimals ? .decimalPad : .numberPad)
            .multilineTextAlignment(.center)
            .font(.body.weight(.semibold).monospacedDigit())
            .padding(.vertical, 5)
            .background(Color.white.opacity(focused ? 0.14 : 0.07), in: RoundedRectangle(cornerRadius: 8))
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
                let parsed = Double(new.replacingOccurrences(of: ",", with: "."))
                if parsed != value { value = parsed }
            }
            .onChange(of: value) { _, new in
                guard !focused else {
                    if Double(text.replacingOccurrences(of: ",", with: ".")) != new { text = Self.format(new) }
                    return
                }
                // Changed from outside (Apply, previous values): show it and treat it as the starting value.
                // If the field already shows it, the change came from typing here, so leave `committed` alone.
                guard Double(text.replacingOccurrences(of: ",", with: ".")) != new else { return }
                text = Self.format(new)
                committed = text
            }
    }

    static func format(_ value: Double?) -> String {
        guard let value else { return "" }
        return WeightUnit.format(value).replacingOccurrences(of: ",", with: "")
    }
}

/// Countdown shown at the bottom of the logger while resting.
struct RestTimerBar: View {
    @Environment(WorkoutSession.self) private var session

    var body: some View {
        if let end = session.restEnd {
            HStack(spacing: 12) {
                Button("−15") { session.adjustRest(by: -15) }
                    .buttonStyle(.bordered)
                Spacer()
                VStack(spacing: 2) {
                    Text(timerInterval: Date.now...end, countsDown: true)
                        .font(.title2.bold().monospacedDigit())
                    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                        ProgressView(value: max(session.restRemaining, 0), total: max(session.restTotal, 1))
                            .tint(Theme.accent)
                            .frame(width: 120)
                    }
                }
                Spacer()
                Button("+15") { session.adjustRest(by: 15) }
                    .buttonStyle(.bordered)
                Button("Skip") { session.skipRest() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
        }
    }
}
