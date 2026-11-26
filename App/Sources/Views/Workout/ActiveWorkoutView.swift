import SwiftData
import SwiftUI

struct ActiveWorkoutView: View {
    @Environment(WorkoutSession.self) private var session
    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.modelContext) private var context

    @State private var previous: [String: [WorkoutSet]] = [:]
    @State private var showPicker = false
    @State private var replacing: WorkoutExercise?
    @State private var confirmDiscard = false
    @State private var showFinish = false
    @State private var noSetsAlert = false

    var body: some View {
        NavigationStack {
            if let workout = session.workout {
                content(workout)
            } else {
                Color.clear
            }
        }
    }

    private func content(_ workout: Workout) -> some View {
        @Bindable var workout = workout
        return List {
            Section {
                TextField("Workout name", text: $workout.name)
                    .font(.title3.bold())
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Duration").font(.caption).foregroundStyle(.secondary)
                        Text(workout.startedAt, style: .timer).font(.headline.monospacedDigit()).foregroundStyle(Theme.accent)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    StatTile(title: "Volume", value: unitText(workout.volume))
                    StatTile(title: "Sets", value: "\(workout.completedSets.count)")
                }
            }

            ForEach(workout.orderedExercises) { entry in
                ExerciseLogSection(entry: entry, previous: previous[entry.exerciseID] ?? [],
                                   onReplace: { replacing = entry })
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

                Button(role: .destructive) {
                    confirmDiscard = true
                } label: {
                    Text("Discard Workout").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
                .listRowBackground(Color.clear)
            }
        }
        .listSectionSpacing(14)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Log Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    session.isExpanded = false
                } label: {
                    Image(systemName: "chevron.down")
                }
                .accessibilityLabel("Minimise")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Finish") {
                    dismissKeyboard()
                    if session.hasCompletedSets { showFinish = true } else { noSetsAlert = true }
                }
                .buttonStyle(.borderedProminent)
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { dismissKeyboard() }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if session.restEnd != nil { RestTimerBar() }
        }
        .navigationDestination(for: ExerciseInfo.self) { ExerciseDetailView(info: $0) }
        .task(id: workout.exercises.map(\.exerciseID)) {
            for id in Set(workout.exercises.map(\.exerciseID)) where previous[id] == nil {
                previous[id] = Stats.previousSets(of: id, before: workout.startedAt, in: context)
            }
        }
        .sheet(isPresented: $showPicker) {
            ExercisePickerView { session.add($0) }
        }
        .sheet(item: $replacing) { entry in
            ExercisePickerView(title: "Replace Exercise", allowsMultiple: false) { picked in
                if let info = picked.first { session.replace(entry, with: info) }
            }
        }
        .sheet(isPresented: $showFinish) {
            FinishWorkoutView(workout: workout)
        }
        .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard Workout", role: .destructive) { session.discard() }
        } message: {
            Text("Everything logged in this workout will be deleted.")
        }
        .alert("No completed sets", isPresented: $noSetsAlert) {
            Button("Keep Logging", role: .cancel) {}
            Button("Discard Workout", role: .destructive) { session.discard() }
        } message: {
            Text("Tick off at least one set to save this workout.")
        }
    }

    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    private func unitText(_ kg: Double) -> String { unit.formatTotal(kg) }
}

/// One exercise in the logger: header, notes, rest timer, set table, add-set button.
struct ExerciseLogSection: View {
    @Bindable var entry: WorkoutExercise
    let previous: [WorkoutSet]
    let onReplace: () -> Void

    @Environment(WorkoutSession.self) private var session
    @Environment(ExerciseCatalog.self) private var catalog
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg

    static let restOptions = [0, 30, 45, 60, 90, 120, 150, 180, 240, 300]

    var body: some View {
        let info = catalog[entry.exerciseID]
        let tracking = info?.tracking ?? .weightReps
        Section {
            HStack(spacing: 12) {
                NavigationLink(value: info) {
                    HStack(spacing: 12) {
                        ExerciseThumbnail(info: info, size: 44)
                        Text(catalog.name(entry.exerciseID))
                            .font(.headline)
                            .foregroundStyle(Theme.accent)
                            .multilineTextAlignment(.leading)
                    }
                }
                .disabled(info == nil)
                Spacer()
                menu
            }
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }

            TextField("Add notes", text: $entry.notes, axis: .vertical)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Menu {
                Picker("Rest timer", selection: $entry.restSeconds) {
                    ForEach(Self.restOptions, id: \.self) { s in
                        Text(s == 0 ? "Off" : Durations.clock(s)).tag(s)
                    }
                }
            } label: {
                Label("Rest timer: \(entry.restSeconds == 0 ? "Off" : Durations.clock(entry.restSeconds))", systemImage: "timer")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.accent)
            }

            SetHeaderRow(tracking: tracking, unit: unit)

            let sets = entry.orderedSets
            ForEach(Array(sets.enumerated()), id: \.element.persistentModelID) { index, set in
                SetRow(set: set, number: number(of: set, in: sets), tracking: tracking,
                       previous: previous.indices.contains(index) ? previous[index] : nil,
                       onToggle: {
                           dismissKeyboard()
                           session.toggle(set, in: entry, previous: previous.indices.contains(index) ? previous[index] : nil)
                       })
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            withAnimation { session.remove(set, from: entry) }
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
            }

            Button {
                withAnimation { session.addSet(to: entry) }
            } label: {
                Label("Add Set", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.secondary)
        }
    }

    private var menu: some View {
        Menu {
            Button("Replace Exercise", systemImage: "arrow.triangle.2.circlepath", action: onReplace)
            Button("Move Up", systemImage: "arrow.up") { withAnimation { session.move(entry, by: -1) } }
            Button("Move Down", systemImage: "arrow.down") { withAnimation { session.move(entry, by: 1) } }
            Divider()
            Button("Remove Exercise", systemImage: "trash", role: .destructive) {
                withAnimation { session.remove(entry) }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.headline)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
    }

    /// Normal sets are numbered 1, 2, 3…; other kinds show their letter.
    private func number(of set: WorkoutSet, in sets: [WorkoutSet]) -> Int {
        sets.prefix { $0 != set }.filter { $0.kind != .warmup }.count + 1
    }
}

struct SetHeaderRow: View {
    let tracking: Tracking
    let unit: WeightUnit
    /// Routine editor: no previous values or tick column.
    var planning = false

    var body: some View {
        HStack(spacing: 8) {
            Text("SET").frame(width: 34)
            Text(planning ? "TARGET" : "PREVIOUS").frame(maxWidth: .infinity)
            switch tracking {
            case .weightReps:
                Text(unit.rawValue.uppercased()).frame(width: 64)
                Text("REPS").frame(width: 52)
            case .weightedReps:
                Text("+\(unit.rawValue.uppercased())").frame(width: 64)
                Text("REPS").frame(width: 52)
            case .reps:
                Text("REPS").frame(width: 64)
            case .duration:
                Text("SEC").frame(width: 64)
            }
            Image(systemName: "checkmark").frame(width: 36).opacity(planning ? 0 : 1)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
    }
}

struct SetRow: View {
    @Bindable var set: WorkoutSet
    let number: Int
    let tracking: Tracking
    let previous: WorkoutSet?
    let onToggle: () -> Void

    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg

    var body: some View {
        HStack(spacing: 8) {
            kindMenu.frame(width: 34)

            Button {
                guard let previous else { return }
                set.weight = previous.weight
                set.reps = previous.reps
                set.seconds = previous.seconds
            } label: {
                Text(previous.map { SetText.describe($0, tracking: tracking, unit: unit) } ?? "–")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)

            switch tracking {
            case .weightReps, .weightedReps:
                NumberField(value: weightBinding, placeholder: previous?.weight.map(unit.number) ?? "0", decimals: true)
                    .frame(width: 64)
                NumberField(value: intBinding(\.reps), placeholder: previous?.reps.map(String.init) ?? "0", decimals: false)
                    .frame(width: 52)
            case .reps:
                NumberField(value: intBinding(\.reps), placeholder: previous?.reps.map(String.init) ?? "0", decimals: false)
                    .frame(width: 64)
            case .duration:
                NumberField(value: intBinding(\.seconds), placeholder: previous?.seconds.map(String.init) ?? "0", decimals: false)
                    .frame(width: 64)
            }

            Button(action: onToggle) {
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.bold))
                    .frame(width: 36, height: 30)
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
                .foregroundStyle(badgeColor)
                .frame(width: 30, height: 30)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var badgeColor: Color {
        switch set.kind {
        case .normal: .primary
        case .warmup: Theme.gold
        case .drop: .purple
        case .failure: .red
        }
    }

    private var weightBinding: Binding<Double?> {
        Binding(get: { set.weight.map(unit.fromKg) }, set: { set.weight = $0.map(unit.toKg) })
    }

    private func intBinding(_ key: ReferenceWritableKeyPath<WorkoutSet, Int?>) -> Binding<Double?> {
        Binding(get: { set[keyPath: key].map(Double.init) }, set: { set[keyPath: key] = $0.map { Int($0.rounded()) } })
    }
}

/// Number entry that keeps what you type (so "62." survives) and writes the parsed value live.
struct NumberField: View {
    @Binding var value: Double?
    let placeholder: String
    let decimals: Bool

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .keyboardType(decimals ? .decimalPad : .numberPad)
            .multilineTextAlignment(.center)
            .font(.body.weight(.semibold).monospacedDigit())
            .padding(.vertical, 5)
            .background(Color.white.opacity(focused ? 0.14 : 0.07), in: RoundedRectangle(cornerRadius: 8))
            .focused($focused)
            .onAppear { text = Self.format(value) }
            .onChange(of: text) { _, new in
                let parsed = Double(new.replacingOccurrences(of: ",", with: "."))
                if parsed != value { value = parsed }
            }
            .onChange(of: value) { _, new in
                if !focused || Double(text.replacingOccurrences(of: ",", with: ".")) != new { text = Self.format(new) }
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
