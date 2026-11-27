import SwiftData
import SwiftUI

struct HistoryView: View {
    @Query(filter: #Predicate<Workout> { $0.endedAt != nil }, sort: \Workout.startedAt, order: .reverse)
    private var workouts: [Workout]

    var body: some View {
        let months = Dictionary(grouping: workouts) { Calendar.current.dateInterval(of: .month, for: $0.startedAt)?.start ?? $0.startedAt }
        let keys = months.keys.sorted(by: >)
        List {
            ForEach(keys, id: \.self) { month in
                let list = months[month] ?? []
                Section {
                    ForEach(list) { workout in
                        NavigationLink(value: workout) {
                            WorkoutCard(workout: workout)
                        }
                        .listRowBackground(Theme.iron)
                        .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 14))
                    }
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(month.formatted(.dateTime.month(.wide).year()))
                            .font(.display(20, .bold))
                            .foregroundStyle(Theme.chalk)
                        Spacer()
                        Text("\(list.count) workout\(list.count == 1 ? "" : "s")")
                            .font(.system(size: TypeScale.size(14), weight: .medium))
                            .foregroundStyle(Theme.ash)
                    }
                    .textCase(nil)
                    .padding(.horizontal, -16)
                    .padding(.bottom, 4)
                }
            }
        }
        .inkList()
        .listSectionSpacing(24)
        .overlay {
            if workouts.isEmpty {
                ContentUnavailableView {
                    Label("No workouts yet", systemImage: "clock.arrow.circlepath")
                } description: {
                    Text("Finish a workout and it shows up here, with your totals and records.")
                }
            }
        }
        .navigationTitle("History")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    CalendarView()
                } label: {
                    Label("Calendar", systemImage: "calendar")
                }
            }
        }
        .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
        .navigationDestination(for: ExerciseInfo.self) { ExerciseDetailView(info: $0) }
    }
}

/// A finished workout: the date as a column, then name, totals and the exercises' figures.
struct WorkoutCard: View {
    let workout: Workout
    @Environment(ExerciseCatalog.self) private var catalog
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @AppStorage("bodyweight") private var bodyweight = 0.0

    var body: some View {
        let exercises = workout.orderedExercises
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 0) {
                Text(workout.startedAt.formatted(.dateTime.day()))
                    .font(.number(26, .heavy))
                    .foregroundStyle(Theme.chalk)
                Text(workout.startedAt.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.system(size: TypeScale.size(13), weight: .semibold))
                    .foregroundStyle(Theme.ash)
            }
            .frame(width: 44)

            VStack(alignment: .leading, spacing: 9) {
                Text(workout.name)
                    .font(.display(16, .bold))
                    .foregroundStyle(Theme.chalk)
                    .lineLimit(1)
                HStack(spacing: 14) {
                    metric(Durations.short(workout.duration), nil)
                    metric(unit.formatTotal(workout.volume(catalog, bodyweight: bodyweight)), "lifted")
                    metric("\(workout.completedSets.count)", workout.completedSets.count == 1 ? "set" : "sets")
                }
                HStack(spacing: -6) {
                    ForEach(exercises.prefix(6)) { entry in
                        ExerciseThumbnail(info: catalog[entry.exerciseID], size: 30)
                            .overlay(RoundedRectangle(cornerRadius: 30 * 0.24, style: .continuous).strokeBorder(Theme.iron, lineWidth: 2))
                    }
                    if exercises.count > 6 {
                        Text("+\(exercises.count - 6)")
                            .font(.system(size: TypeScale.size(12), weight: .bold))
                            .foregroundStyle(Theme.ash)
                            .padding(.leading, 12)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func metric(_ value: String, _ label: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value).font(.system(size: TypeScale.size(14), weight: .semibold).monospacedDigit()).foregroundStyle(Theme.chalk)
            if let label { Text(label).font(.system(size: TypeScale.size(13))).foregroundStyle(Theme.ash) }
        }
        .lineLimit(1)
    }
}

struct WorkoutDetailView: View {
    let workout: Workout

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(WorkoutSession.self) private var session
    @Environment(ExerciseCatalog.self) private var catalog
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @AppStorage("bodyweight") private var bodyweight = 0.0
    @Environment(\.overlay) private var overlay
    @State private var editing = false
    @State private var records: [PersonalRecord] = []

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(workout.name).font(.display(26, .heavy)).foregroundStyle(Theme.chalk)
                    Text(workout.startedAt.formatted(date: .complete, time: .shortened))
                        .font(.system(size: TypeScale.size(15)))
                        .foregroundStyle(Theme.ash)
                }
                HStack {
                    StatTile(title: "Duration", value: Durations.short(workout.duration))
                    StatTile(title: "Volume", value: unit.formatTotal(workout.volume(catalog, bodyweight: bodyweight)))
                    StatTile(title: "Records", value: "\(records.count)", tint: records.isEmpty ? Theme.chalk : Theme.signal)
                }
                if !workout.notes.isEmpty {
                    Text(workout.notes).font(.subheadline)
                }
            }
            let letters = Superset.letters(for: workout.orderedExercises.map(\.supersetGroup))
            ForEach(workout.orderedExercises) { entry in
                let info = catalog[entry.exerciseID]
                let letter = entry.supersetGroup.flatMap { letters[$0] }
                Section {
                    NavigationLink(value: info) {
                        HStack(spacing: 12) {
                            ExerciseThumbnail(info: info, size: 40)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(catalog.name(entry.exerciseID)).font(.display(16, .bold)).foregroundStyle(Theme.chalk)
                                if let letter { SupersetTag(letter: letter) }
                            }
                        }
                    }
                    .disabled(info == nil)
                    .listRowBackground(SupersetRowBackground(letter: letter))
                    if !entry.notes.isEmpty {
                        Text(entry.notes).font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(Array(entry.orderedSets.enumerated()), id: \.offset) { i, set in
                        HStack {
                            Text(set.kind.badge ?? "\(entry.orderedSets.prefix(i).filter { $0.kind != .warmup }.count + 1)")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(set.kind == .normal ? Theme.ash : SetText.color(set.kind))
                                .frame(width: 26, alignment: .leading)
                            Text(SetText.describe(set, tracking: info?.tracking ?? .weightReps, unit: unit, withRPE: true))
                                .font(.subheadline.monospacedDigit())
                            Spacer()
                            if records.contains(where: { $0.exerciseID == entry.exerciseID }),
                               set.estimatedOneRepMax == entry.sets.compactMap(\.estimatedOneRepMax).max(), set.estimatedOneRepMax != nil {
                                Image(systemName: "trophy.fill").foregroundStyle(Theme.gold).font(.caption)
                            }
                        }
                    }
                }
            }
        }
        .inkList()
        .navigationTitle("Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { editing = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    overlay.menu(workout.name, subtitle: workout.startedAt.formatted(date: .complete, time: .omitted), [
                        [.action("Repeat workout", icon: "arrow.clockwise",
                                 subtitle: session.isActive ? "Finish the current workout first" : "Start it again with the same sets",
                                 disabled: session.isActive) { session.repeatWorkout(workout) },
                         .action("Save as routine", icon: "square.and.arrow.down", subtitle: "Start it in one tap next time") { saveAsRoutine() }],
                        [.action("Delete workout", icon: "trash", destructive: true) { confirmDelete() }],
                    ])
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
            }
        }
        .onAppear { records = Stats.newRecords(in: workout, context: context) }
        .sheet(isPresented: $editing, onDismiss: {
            records = Stats.newRecords(in: workout, context: context)
        }) {
            EditWorkoutView(workout: workout).overlayHost()
        }
    }

    private func confirmDelete() {
        overlay.confirm("Delete this workout?", message: "Its sets and records go too, and it's removed from Apple Health. This can't be undone.",
                        confirm: "Delete workout", destructive: true) {
            let healthID = workout.healthID
            context.delete(workout)
            context.saveOrLog()
            Task { await HealthSync.shared.delete(healthID: healthID) }
            dismiss()
            overlay.toast("Workout deleted", icon: "trash")
        }
    }

    private func saveAsRoutine() {
        let routine = Routine(name: workout.name)
        for entry in workout.orderedExercises {
            let e = RoutineExercise(exerciseID: entry.exerciseID, order: entry.order, restSeconds: entry.restSeconds,
                                    supersetGroup: entry.supersetGroup)
            e.sets = entry.orderedSets.map {
                RoutineSet(order: $0.order, kind: $0.kind, weight: $0.weight, reps: $0.reps, seconds: $0.seconds, distance: $0.distance)
            }
            routine.exercises.append(e)
        }
        context.insert(routine)
        context.saveOrLog()
        overlay.toast("Saved as a routine on the Workout tab", icon: "square.and.arrow.down")
    }
}
