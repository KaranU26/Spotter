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
                Section(month.formatted(.dateTime.month(.wide).year())) {
                    ForEach(months[month] ?? []) { workout in
                        NavigationLink(value: workout) {
                            WorkoutCard(workout: workout)
                        }
                    }
                }
            }
        }
        .overlay {
            if workouts.isEmpty {
                ContentUnavailableView("No workouts yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Finished workouts show up here."))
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

struct WorkoutCard: View {
    let workout: Workout
    @Environment(ExerciseCatalog.self) private var catalog
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @AppStorage("bodyweight") private var bodyweight = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(workout.name).font(.headline)
                Text(workout.startedAt.formatted(.dateTime.weekday(.wide).day().month().hour().minute()))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 16) {
                Label(Durations.short(workout.duration), systemImage: "clock")
                Label(unit.formatTotal(workout.volume(catalog, bodyweight: bodyweight)), systemImage: "scalemass")
                Label("\(workout.completedSets.count) set\(workout.completedSets.count == 1 ? "" : "s")", systemImage: "list.bullet")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(workout.orderedExercises.prefix(4)) { entry in
                    HStack(spacing: 8) {
                        ExerciseThumbnail(info: catalog[entry.exerciseID], size: 24)
                        Text("\(entry.sets.count) × \(catalog.name(entry.exerciseID))").font(.subheadline)
                    }
                }
                if workout.exercises.count > 4 {
                    Text("+ \(workout.exercises.count - 4) more").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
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
    @State private var confirmDelete = false
    @State private var savedRoutine = false
    @State private var editing = false
    @State private var records: [PersonalRecord] = []

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(workout.name).font(.title2.bold())
                    Text(workout.startedAt.formatted(date: .complete, time: .shortened))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    StatTile(title: "Duration", value: Durations.short(workout.duration))
                    StatTile(title: "Volume", value: unit.formatTotal(workout.volume(catalog, bodyweight: bodyweight)))
                    StatTile(title: "Records", value: "\(records.count)", systemImage: "trophy")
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
                                Text(catalog.name(entry.exerciseID)).font(.headline)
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
                                .foregroundStyle(set.kind == .normal ? Color.secondary : Theme.gold)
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
        .navigationTitle("Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { editing = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Repeat Workout", systemImage: "arrow.clockwise") {
                        session.repeatWorkout(workout)
                    }
                    .disabled(session.isActive)
                    Button("Save as Routine", systemImage: "square.and.arrow.down") { saveAsRoutine() }
                    Divider()
                    Button("Delete Workout", systemImage: "trash", role: .destructive) { confirmDelete = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .onAppear { records = Stats.newRecords(in: workout, context: context) }
        .sheet(isPresented: $editing, onDismiss: {
            records = Stats.newRecords(in: workout, context: context)
        }) {
            EditWorkoutView(workout: workout)
        }
        .alert("Delete this workout?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete Workout", role: .destructive) {
                let healthID = workout.healthID
                context.delete(workout)
                context.saveOrLog()
                Task { await HealthSync.shared.delete(healthID: healthID) }
                dismiss()
            }
        } message: {
            Text("This can't be undone.")
        }
        .alert("Saved as routine", isPresented: $savedRoutine) {
            Button("OK") {}
        } message: {
            Text("Find \"\(workout.name)\" under Routines on the Workout tab.")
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
        savedRoutine = true
    }
}
