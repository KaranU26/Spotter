import SwiftData
import SwiftUI

/// Name, notes and a last look before saving.
struct FinishWorkoutView: View {
    let workout: Workout

    @Environment(WorkoutSession.self) private var session
    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @AppStorage("bodyweight") private var bodyweight = 0.0
    @State private var name = ""
    @State private var notes = ""

    var body: some View {
        let unfinished = workout.exercises.flatMap(\.sets).filter { !$0.completed }.count
        NavigationStack {
            Form {
                Section {
                    TextField("Workout name", text: $name)
                        .font(.headline)
                    TextField("How did it go?", text: $notes, axis: .vertical)
                        .lineLimit(3...6)
                }
                Section {
                    HStack {
                        StatTile(title: "Duration", value: Durations.short(workout.duration))
                        StatTile(title: "Volume", value: unit.formatTotal(workout.volume(catalog, bodyweight: bodyweight)))
                        StatTile(title: "Sets", value: "\(workout.completedSets.count)")
                    }
                }
                Section("Exercises") {
                    ForEach(workout.orderedExercises) { entry in
                        let done = entry.sets.filter(\.completed).count
                        if done > 0 {
                            HStack {
                                ExerciseThumbnail(info: catalog[entry.exerciseID], size: 36)
                                Text(catalog.name(entry.exerciseID))
                                Spacer()
                                Text("\(done) set\(done == 1 ? "" : "s")").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if unfinished > 0 {
                    Section {
                        Label("\(unfinished) unticked set\(unfinished == 1 ? "" : "s") will be removed.", systemImage: "info.circle")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Finish Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        dismiss()
                        session.finish(name: name, notes: notes)
                    }
                    .bold()
                }
            }
            .onAppear {
                name = workout.name
                notes = workout.notes
            }
        }
        .presentationDetents([.large])
    }
}

/// Shown after saving: totals and any records beaten.
struct WorkoutSummaryView: View {
    let workout: Workout

    @Environment(\.modelContext) private var context
    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @AppStorage("bodyweight") private var bodyweight = 0.0
    @State private var records: [PersonalRecord] = []
    @Query(filter: #Predicate<Workout> { $0.endedAt != nil }) private var finished: [Workout]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: records.isEmpty ? "checkmark.seal.fill" : "trophy.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(records.isEmpty ? Theme.accent : Theme.gold)
                        .padding(.top, 24)
                    VStack(spacing: 4) {
                        Text("Workout #\(finished.count)").font(.subheadline).foregroundStyle(.secondary)
                        Text(workout.name).font(.title.bold()).multilineTextAlignment(.center)
                    }
                    Card {
                        HStack {
                            StatTile(title: "Duration", value: Durations.short(workout.duration))
                            StatTile(title: "Volume", value: unit.formatTotal(workout.volume(catalog, bodyweight: bodyweight)))
                            StatTile(title: "Sets", value: "\(workout.completedSets.count)")
                        }
                    }
                    if !records.isEmpty {
                        Card {
                            Label("New personal records", systemImage: "trophy.fill")
                                .font(.headline)
                                .foregroundStyle(Theme.gold)
                            ForEach(records) { record in
                                HStack {
                                    ExerciseThumbnail(info: catalog[record.exerciseID], size: 36)
                                    VStack(alignment: .leading) {
                                        Text(catalog.name(record.exerciseID)).font(.subheadline.weight(.semibold))
                                        Text(record.kind.rawValue).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(value(record)).font(.subheadline.monospacedDigit().bold())
                                }
                            }
                        }
                    }
                    Card {
                        ForEach(workout.orderedExercises) { entry in
                            HStack {
                                Text("\(entry.sets.count) × \(catalog.name(entry.exerciseID))")
                                Spacer()
                            }
                            .font(.subheadline)
                        }
                    }
                }
                .padding(16)
            }
            .background(Theme.background)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.bold()
                }
            }
            .onAppear { records = Stats.newRecords(in: workout, context: context) }
        }
    }

    private func value(_ r: PersonalRecord) -> String {
        switch r.kind {
        case .heaviest: unit.format(r.value)
        case .oneRepMax: unit.formatEstimate(r.value)
        case .setVolume: unit.formatTotal(r.value)
        case .reps: "\(Int(r.value)) reps"
        case .hold: Durations.clock(Int(r.value))
        }
    }
}
