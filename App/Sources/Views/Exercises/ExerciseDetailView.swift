import Charts
import SwiftData
import SwiftUI

extension EnvironmentValues {
    /// True under screens that hold unsaved or privately-saved references to exercise ids (the workout logger, the edit-workout
    /// flow, the routine editor, the import matcher). There a custom exercise can only be archived, never really deleted.
    @Entry var exerciseDetailInsideEditor = false
}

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
    @Environment(\.exerciseDetailInsideEditor) private var insideEditor

    /// Latest version, so edits to a custom exercise show straight away.
    private var info: ExerciseInfo { catalog[initial.id] ?? initial }

    private var customExercise: CustomExercise? {
        let id = initial.id
        return try? context.fetch(FetchDescriptor<CustomExercise>(predicate: #Predicate { $0.id == id })).first
    }

    enum Removal: Equatable { case restore, archive, delete }

    /// What the custom-exercise menu offers. Delete only when a successful check found no use and no editor could be holding
    /// the id; a failed check counts as used.
    static func removal(isArchived: Bool, usage: (workouts: Int, routines: Int)?, insideEditor: Bool) -> Removal {
        if isArchived { return .restore }
        if insideEditor || Stats.isUsed(usage) { return .archive }
        return .delete
    }

    /// A failed fetch throws, so the delete path can tell it from "no such exercise".
    private func lookupCustom() throws -> CustomExercise? {
        let id = initial.id
        return try context.fetch(FetchDescriptor<CustomExercise>(predicate: #Predicate { $0.id == id })).first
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
            .padding(.bottom, showsStart && !info.isArchived ? 70 : 0)
        }
        .background(Theme.ink)
        .safeAreaInset(edge: .bottom) {
            if showsStart, !info.isArchived {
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
                        let usage = Stats.usage(of: info.id, in: context)
                        let edit = MenuItem.action("Edit exercise", icon: "pencil", subtitle: "Name, muscles, animation") {
                            editingCustom = customExercise
                        }
                        let second: MenuItem
                        switch Self.removal(isArchived: info.isArchived, usage: usage, insideEditor: insideEditor) {
                        case .restore:
                            second = .action("Restore exercise", icon: "arrow.uturn.backward") { setArchived(false) }
                        case .archive:
                            let used = usage.flatMap { Stats.isUsed($0) ? "Used in " + Stats.usageText($0) : nil }
                            second = .action("Archive exercise", icon: "archivebox",
                                             subtitle: used ?? (insideEditor ? "Can't delete while editing" : nil)) { confirmArchive() }
                        case .delete:
                            second = .action("Delete exercise", icon: "trash", destructive: true) { confirmDelete() }
                        }
                        overlay.menu(info.name, subtitle: "Custom exercise", [[edit], [second]])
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
                ExerciseAnimationView(info: info, outline: 2, speed: speed, controlAlignment: .bottomLeading,
                                      extendsUnderSafeArea: true)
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

    /// A used exercise is archived, never deleted, so the workouts and routines that use it keep resolving it.
    private func confirmArchive() {
        overlay.confirm("Archive \(info.name)?",
                        message: "It's hidden from your library and the exercise picker. Workouts and routines that use it keep it. You can restore it in Settings › Archived exercises.",
                        confirm: "Archive exercise") {
            if setArchived(true) { dismiss() }
        }
    }

    /// Flips the flag and saves. On a missing exercise or a failed save the flag is reverted and an error toast shows;
    /// the catalog is reloaded and the success toast shown only after the save.
    @discardableResult
    private func setArchived(_ archived: Bool) -> Bool {
        let name = info.name
        guard let custom = customExercise else {
            overlay.toast("Couldn't find that exercise", icon: "exclamationmark")
            return false
        }
        custom.isArchived = archived
        do {
            try context.save()
        } catch {
            custom.isArchived = !archived
            overlay.toast(archived ? "Couldn't archive \(name)" : "Couldn't restore \(name)", icon: "exclamationmark")
            return false
        }
        catalog.reloadCustom(from: context)
        if !archived { overlay.toast("Restored \(name)") }
        return true
    }

    private func confirmDelete() {
        overlay.confirm("Delete \(info.name)?", message: "It isn't used in any workout or routine.",
                        confirm: "Delete exercise", destructive: true) {
            guard !insideEditor else {   // belt and braces: the menu doesn't offer Delete here
                overlay.toast("Archive it instead while you're editing a workout or routine", icon: "exclamationmark")
                return
            }
            // Flush other pending work first (a live workout's edits, say). Only then is the rollback below safe: it
            // can discard nothing but this delete. If the flush fails, stop with that work intact.
            if context.hasChanges {
                do { try context.save() } catch {
                    overlay.toast("Couldn't save your changes first, so nothing was deleted", icon: "exclamationmark")
                    return
                }
            }
            // Re-checked at confirm time: only a successful check that finds no use ever deletes.
            guard let usage = Stats.usage(of: initial.id, in: context) else {
                overlay.toast("Couldn't check whether this exercise is used, so it wasn't deleted", icon: "exclamationmark")
                return
            }
            guard usage.workouts + usage.routines == 0 else {
                overlay.toast("It's used in \(Stats.usageText(usage)), so it can't be deleted", icon: "exclamationmark")
                return
            }
            let found: CustomExercise?
            do { found = try lookupCustom() } catch {
                overlay.toast("Couldn't delete \u{2014} try again", icon: "exclamationmark")
                return
            }
            guard let custom = found else {
                overlay.toast("This exercise no longer exists", icon: "exclamationmark")
                catalog.reloadCustom(from: context)
                dismiss()
                return
            }
            context.delete(custom)
            do {
                try context.save()
            } catch {
                context.rollback()   // safe: the flush above means only the delete is pending
                overlay.toast("Couldn't delete \(info.name)", icon: "exclamationmark")
                return
            }
            catalog.reloadCustom(from: context)
            dismiss()
        }
    }

    private var animationCard: some View {
        ExerciseAnimationView(info: info, speed: speed, active: !fullScreen && editingCustom == nil,
                              controlAlignment: .bottomLeading)
            .frame(height: 360)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.stage, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.stage, style: .continuous).strokeBorder(Theme.rule.opacity(0.6)))
            .overlay(alignment: .topTrailing) {
                Button {
                    fullScreen = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").padding(10).frame(minWidth: 44, minHeight: 44)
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
                    // Sits to the right of the play/pause button.
                    .padding(.leading, 64)
                    .padding(.bottom, 24)
            }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text(info.name).font(.display(28, .heavy)).foregroundStyle(Theme.chalk)
                if info.isArchived {
                    Label("Archived", systemImage: "archivebox")
                        .font(.system(size: TypeScale.size(15), weight: .semibold))
                        .foregroundStyle(Theme.ash)
                }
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
