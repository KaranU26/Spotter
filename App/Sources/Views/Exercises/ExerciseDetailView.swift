import Charts
import SwiftData
import SwiftUI

struct ExerciseDetailView: View {
    let initial: ExerciseInfo
    /// The Start button, off inside the logger and the exercise picker.
    let showsStart: Bool

    init(info: ExerciseInfo, showsStart: Bool = true) {
        initial = info
        self.showsStart = showsStart
    }

    @Environment(WorkoutSession.self) private var session

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(ExerciseCatalog.self) private var catalog
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @State private var page: Page = .summary
    @State private var sessions: [ExerciseSession] = []
    @State private var fullScreen = false
    @State private var speed: Float = 1
    @State private var editingCustom: CustomExercise?
    @Environment(\.overlay) private var overlay

    /// Latest version, so edits to a custom exercise show straight away.
    private var info: ExerciseInfo { catalog[initial.id] ?? initial }

    private var customExercise: CustomExercise? {
        let id = initial.id
        return try? context.fetch(FetchDescriptor<CustomExercise>(predicate: #Predicate { $0.id == id })).first
    }

    enum Page: String, CaseIterable { case summary = "Summary", history = "History", howTo = "How to" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                animationCard
                header
                MusclesWorkedCard(info: info)
                SegmentedTabs(options: Page.allCases.map { ($0, $0.rawValue) }, selection: $page)

                switch page {
                case .summary: summary
                case .history: history
                case .howTo: howTo
                }
            }
            .padding(16)
            .padding(.bottom, showsStart ? 70 : 0)
        }
        .background(Theme.ink)
        .safeAreaInset(edge: .bottom) {
            if showsStart {
                Button {
                    startWithThis()
                } label: {
                    Label(session.isActive ? "Add to workout" : "Start workout", systemImage: session.isActive ? "plus" : "play.fill")
                }
                .buttonStyle(.primaryLarge)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            }
        }
        .navigationTitle(info.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { sessions = Stats.sessions(of: info.id, in: context) }
        .toolbar {
            // The big heading under the stage already names it.
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
            if info.isCustom {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        overlay.menu(info.name, subtitle: "Custom exercise", [
                            [.action("Edit exercise", icon: "pencil", subtitle: "Name, muscles, animation") { editingCustom = customExercise }],
                            [.action("Delete exercise", icon: "trash", destructive: true) { confirmDelete() }],
                        ])
                    } label: {
                        Label("More", systemImage: "ellipsis")
                    }
                }
            }
        }
        .sheet(item: $editingCustom) { custom in
            CustomExerciseEditor(existing: custom).overlayHost()
        }
        .fullScreenCover(isPresented: $fullScreen) {
            ZStack(alignment: .topTrailing) {
                ExerciseAnimationView(info: info, outline: 2, speed: speed)
                    .ignoresSafeArea()
                Button {
                    fullScreen = false
                } label: {
                    Image(systemName: "xmark").font(.headline).padding(12)
                }
                .buttonStyle(.glass)
                .padding()
            }
        }
    }

    private func confirmDelete() {
        overlay.confirm("Delete \(info.name)?", message: "Workouts that used it keep their sets, listed as a deleted exercise.",
                        confirm: "Delete exercise", destructive: true) {
            if let custom = customExercise { context.delete(custom) }
            context.saveOrLog()
            catalog.reloadCustom(from: context)
            dismiss()
        }
    }

    private var animationCard: some View {
        ExerciseAnimationView(info: info, speed: speed)
            .frame(height: 360)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.stage, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.stage, style: .continuous).strokeBorder(Theme.rule.opacity(0.6)))
            .overlay(alignment: .topTrailing) {
                Button {
                    fullScreen = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").padding(10)
                }
                .buttonStyle(.glass)
                .padding(10)
            }
            .overlay(alignment: .bottomTrailing) {
                SegmentedTabs(options: [(Float(0.25), "¼×"), (Float(0.5), "½×"), (Float(1), "1×")], selection: $speed, compact: true)
                    .frame(width: 138)
                    .padding(12)
                    .accessibilityLabel("Playback speed")
            }
            .overlay(alignment: .bottomLeading) {
                Label("Drag to rotate", systemImage: "rotate.3d")
                    .font(.system(size: TypeScale.size(12), weight: .medium))
                    .foregroundStyle(Theme.ash)
                    .padding(16)
            }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text(info.name).font(.display(28, .heavy)).foregroundStyle(Theme.chalk)
                Text(blurb)
                    .font(.system(size: TypeScale.size(15)))
                    .foregroundStyle(Theme.ash)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: 8) {
                fact("Works", info.muscleName, icon: "figure.strengthtraining.traditional")
                fact("Equipment", info.equipmentName, icon: "dumbbell.fill")
                fact(bestFact.label, bestFact.value, icon: "trophy.fill")
            }
        }
    }

    /// "Works your chest, with help from your triceps and shoulders."
    private var blurb: String {
        let helpers = info.secondary.prefix(3).map { Muscles.name($0).lowercased() }
        let main = "Works your \(info.muscleName.lowercased())"
        guard !helpers.isEmpty else { return main + "." }
        let list = helpers.count == 1 ? helpers[0] : helpers.dropLast().joined(separator: ", ") + " and " + helpers.last!
        return "\(main), with help from your \(list)."
    }

    private var bestFact: (label: String, value: String) {
        let records = ExerciseRecords(sets: sessions.flatMap(\.sets), tracking: info.tracking)
        switch info.tracking {
        case .weightReps, .weightedReps:
            return ("Best", records.heaviest.map(unit.format) ?? "Not yet")
        case .reps, .assistedReps:
            return ("Most reps", records.mostReps.map(String.init) ?? "Not yet")
        case .duration:
            return ("Longest", records.longestHold.map { Durations.clock($0) } ?? "Not yet")
        case .distanceDuration:
            return ("Longest", records.longestDistance.map { "\(WeightUnit.format(unit.fromMetres($0))) \(unit.distanceUnit)" } ?? "Not yet")
        }
    }

    /// Black icon disc, a small label and a bold value.
    private func fact(_ label: String, _ value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.ink)
                .frame(width: 34, height: 34)
                .background(Theme.chalk, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.system(size: TypeScale.size(12), weight: .medium)).foregroundStyle(Theme.ash)
                Text(value).font(.display(15, .bold)).foregroundStyle(Theme.chalk).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// Starts a workout with this exercise, or adds it to the one in progress.
    private func startWithThis() {
        if !session.isActive { session.startEmpty() }
        session.editor?.add([info])
        session.isExpanded = true
    }

    // MARK: Summary

    @ViewBuilder
    private var summary: some View {
        let records = ExerciseRecords(sets: sessions.flatMap(\.sets), tracking: info.tracking)
        Card {
            Text("Personal records").font(.display(17, .bold))
            if sessions.isEmpty {
                Text("Log this exercise to start tracking records.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                    switch info.tracking {
                    case .duration:
                        GridRow {
                            StatTile(title: "Longest hold", value: records.longestHold.map { Durations.clock($0) } ?? "–")
                            StatTile(title: "Sessions", value: "\(sessions.count)")
                        }
                    case .reps, .assistedReps:
                        GridRow {
                            StatTile(title: "Most reps", value: records.mostReps.map(String.init) ?? "–")
                            StatTile(title: "Sessions", value: "\(sessions.count)")
                        }
                    case .distanceDuration:
                        GridRow {
                            StatTile(title: "Longest distance",
                                     value: records.longestDistance.map { "\(WeightUnit.format(unit.fromMetres($0))) \(unit.distanceUnit)" } ?? "–")
                            StatTile(title: "Sessions", value: "\(sessions.count)")
                        }
                    case .weightReps, .weightedReps:
                        GridRow {
                            StatTile(title: "Heaviest", value: records.heaviest.map(unit.format) ?? "–")
                            StatTile(title: "Best est. 1RM", value: records.bestOneRepMax.map(unit.formatEstimate) ?? "–")
                        }
                        GridRow {
                            StatTile(title: "Best set volume", value: records.bestSetVolume.map(unit.formatTotal) ?? "–")
                            StatTile(title: "Most reps", value: records.mostReps.map(String.init) ?? "–")
                        }
                    }
                }
            }
        }

        if sessions.count >= 2 {
            ExerciseProgressChart(sessions: sessions, tracking: info.tracking)
        }

    }

    // MARK: History

    @ViewBuilder
    private var history: some View {
        if sessions.isEmpty {
            ContentUnavailableView("No history yet", systemImage: "clock",
                                   description: Text("Sets you log for \(info.name) will show up here."))
        } else {
            ForEach(sessions) { session in
                Card {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.workout.name).font(.display(16, .bold))
                        Text(session.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(session.sets.enumerated()), id: \.offset) { i, set in
                        HStack {
                            Text(set.kind.badge ?? "\(i + 1)")
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .foregroundStyle(set.kind == .normal ? Theme.ash : SetText.color(set.kind))
                                .frame(width: 24, alignment: .leading)
                            Text(SetText.describe(set, tracking: info.tracking, unit: unit, withRPE: true))
                                .font(.subheadline.monospacedDigit())
                            Spacer()
                            if let e1rm = set.estimatedOneRepMax, info.tracking == .weightReps {
                                Text("1RM \(unit.formatEstimate(e1rm))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: How to

    @ViewBuilder
    private var howTo: some View {
        Card {
            if info.instructions.isEmpty {
                Text("No instructions yet.").foregroundStyle(.secondary)
            }
            ForEach(Array(info.instructions.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(i + 1)")
                        .font(.number(13, .heavy))
                        .frame(width: 26, height: 26)
                        .background(Theme.steel, in: Circle())
                        .foregroundStyle(Theme.chalk)
                    Text(step)
                        .font(.system(size: TypeScale.size(16)))
                        .foregroundStyle(Theme.chalk.opacity(0.9))
                        .lineSpacing(3)
                }
            }
        }
    }
}

/// "80 kg × 5", "12 reps", "+10 kg × 8", "1:30"
enum SetText {
    /// `withRPE` adds " @ 8" when the set has an RPE.
    static func describe(_ set: WorkoutSet, tracking: Tracking, unit: WeightUnit, withRPE: Bool = false) -> String {
        let base: String
        switch tracking {
        case .weightReps:
            base = "\(unit.format(set.weight ?? 0)) × \(set.reps ?? 0)"
        case .reps:
            base = "\(set.reps ?? 0) reps"
        case .weightedReps:
            if let w = set.weight, w > 0 { base = "+\(unit.format(w)) × \(set.reps ?? 0)" } else { base = "\(set.reps ?? 0) reps" }
        case .assistedReps:
            if let w = set.weight, w > 0 { base = "−\(unit.format(w)) × \(set.reps ?? 0)" } else { base = "\(set.reps ?? 0) reps" }
        case .duration:
            base = Durations.clock(set.seconds ?? 0)
        case .distanceDuration:
            let distance = WeightUnit.format(unit.fromMetres(set.distance ?? 0))
            base = "\(distance) \(unit.distanceUnit) in \(Durations.clock(set.seconds ?? 0))"
        }
        if withRPE, let rpe = set.rpe { return "\(base) @ \(WeightUnit.format(rpe))" }
        return base
    }

    static func color(_ kind: SetKind) -> Color {
        switch kind {
        case .normal: Theme.chalk
        case .warmup: Theme.ash
        case .drop: Theme.Plate.blue
        case .failure: Theme.Plate.red
        }
    }
}
