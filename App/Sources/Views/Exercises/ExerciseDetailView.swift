import Charts
import SwiftData
import SwiftUI

struct ExerciseDetailView: View {
    let initial: ExerciseInfo

    init(info: ExerciseInfo) {
        initial = info
    }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(ExerciseCatalog.self) private var catalog
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @State private var page: Page = .summary
    @State private var sessions: [ExerciseSession] = []
    @State private var fullScreen = false
    @State private var speed: Float = 1
    @State private var editingCustom: CustomExercise?
    @State private var confirmDelete = false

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
                Picker("Page", selection: $page) {
                    ForEach(Page.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)

                switch page {
                case .summary: summary
                case .history: history
                case .howTo: howTo
                }
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle(info.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { sessions = Stats.sessions(of: info.id, in: context) }
        .toolbar {
            if info.isCustom {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Edit Exercise", systemImage: "pencil") { editingCustom = customExercise }
                        Button("Delete Exercise", systemImage: "trash", role: .destructive) { confirmDelete = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .sheet(item: $editingCustom) { custom in
            CustomExerciseEditor(existing: custom)
        }
        .alert("Delete \(info.name)?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete Exercise", role: .destructive) {
                if let custom = customExercise { context.delete(custom) }
                context.saveOrLog()
                catalog.reloadCustom(from: context)
                dismiss()
            }
        } message: {
            Text("Workouts that used it keep their sets, listed as a deleted exercise.")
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

    private var animationCard: some View {
        ExerciseAnimationView(info: info, speed: speed)
            .frame(height: 300)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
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
                Menu {
                    Picker("Speed", selection: $speed) {
                        Text("0.25×").tag(Float(0.25))
                        Text("0.5×").tag(Float(0.5))
                        Text("1×").tag(Float(1))
                    }
                } label: {
                    Text(speed == 1 ? "1×" : speed == 0.5 ? "0.5×" : "0.25×")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glass)
                .padding(10)
            }
            .overlay(alignment: .bottomLeading) {
                Label("Drag to rotate", systemImage: "rotate.3d")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(14)
            }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(info.name).font(.title2.bold())
            HStack(spacing: 6) {
                TagLabel(text: info.equipmentName)
                TagLabel(text: info.muscleName, highlighted: true)
                ForEach(info.secondary.prefix(3), id: \.self) { TagLabel(text: Muscles.name($0)) }
            }
        }
    }

    // MARK: Summary

    @ViewBuilder
    private var summary: some View {
        let records = ExerciseRecords(sets: sessions.flatMap(\.sets))
        Card {
            Text("Personal records").font(.headline)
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

        if sessions.count >= 2, info.tracking == .weightReps || info.tracking == .weightedReps {
            Card {
                Text("Estimated 1RM").font(.headline)
                Chart(sessions.reversed()) { session in
                    if let best = session.bestOneRepMax {
                        LineMark(x: .value("Date", session.date), y: .value(unit.rawValue, unit.fromKg(best)))
                            .interpolationMethod(.monotone)
                        PointMark(x: .value("Date", session.date), y: .value(unit.rawValue, unit.fromKg(best)))
                    }
                }
                .foregroundStyle(Theme.accent)
                .frame(height: 180)
            }
        }

        Card {
            Text("Muscles").font(.headline)
            LabeledContent("Primary", value: info.muscleName)
            if !info.secondary.isEmpty {
                LabeledContent("Secondary", value: info.secondary.map(Muscles.name).joined(separator: ", "))
            }
            LabeledContent("Equipment", value: info.equipmentName)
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
                        Text(session.workout.name).font(.headline)
                        Text(session.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(session.sets.enumerated()), id: \.offset) { i, set in
                        HStack {
                            Text(set.kind.badge ?? "\(i + 1)")
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .foregroundStyle(set.kind == .normal ? Color.secondary : Theme.gold)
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
                        .font(.subheadline.bold())
                        .frame(width: 24, height: 24)
                        .background(Theme.accent.opacity(0.2), in: Circle())
                        .foregroundStyle(Theme.accent)
                    Text(step)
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
            base = "\(distance) \(unit.distanceUnit) · \(Durations.clock(set.seconds ?? 0))"
        }
        if withRPE, let rpe = set.rpe { return "\(base) @ \(WeightUnit.format(rpe))" }
        return base
    }

    static func color(_ kind: SetKind) -> Color {
        switch kind {
        case .normal: .primary
        case .warmup: Theme.gold
        case .drop: .purple
        case .failure: .red
        }
    }
}
