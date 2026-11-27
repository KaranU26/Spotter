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
            .inkList()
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

/// Shown after saving: the app's one orchestrated moment. The figure takes a bow on the stage,
/// totals count up, then any records beaten arrive one by one.
struct WorkoutSummaryView: View {
    let workout: Workout

    @Environment(\.modelContext) private var context
    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @AppStorage("bodyweight") private var bodyweight = 0.0
    @State private var records: [PersonalRecord] = []
    @State private var revealed = false
    @Query(filter: #Predicate<Workout> { $0.endedAt != nil }) private var finished: [Workout]

    var body: some View {
        let star = records.first.flatMap { catalog[$0.exerciseID] }
            ?? workout.orderedExercises.first.flatMap { catalog[$0.exerciseID] }
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Stage(info: star, height: 250) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(records.isEmpty ? "Workout \(finished.count) done" : "Workout \(finished.count), \(records.count) new record\(records.count == 1 ? "" : "s")")
                            .font(.system(size: TypeScale.size(14), weight: .semibold))
                            .foregroundStyle(Theme.signalText)
                        Text(workout.name)
                            .font(.display(30, .heavy))
                            .foregroundStyle(Theme.chalk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(20)
                }

                HStack(alignment: .top) {
                    tile(title: workout.duration < 90 ? "Minute" : "Minutes", target: max(workout.duration / 60, 1)) { "\(Int($0.rounded()))" }
                    tile(title: "Lifted", target: unit.fromKg(workout.volume(catalog, bodyweight: bodyweight))) {
                        unit.formatTotal(unit.toKg($0))
                    }
                    tile(title: workout.completedSets.count == 1 ? "Set" : "Sets", target: Double(workout.completedSets.count)) { "\(Int($0.rounded()))" }
                }
                .padding(.horizontal, 4)

                if !records.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeading("Records")
                        ForEach(Array(records.enumerated()), id: \.element.id) { index, record in
                            HStack(spacing: 12) {
                                ExerciseThumbnail(info: catalog[record.exerciseID], size: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(catalog.name(record.exerciseID)).font(.system(size: TypeScale.size(16), weight: .semibold)).foregroundStyle(Theme.chalk)
                                    Text(record.kind.rawValue).font(.system(size: TypeScale.size(14))).foregroundStyle(Theme.ash)
                                }
                                Spacer()
                                Text(value(record)).font(.number(17, .bold)).foregroundStyle(Theme.signalText)
                            }
                            .cardSurface(padding: 12)
                            .opacity(revealed ? 1 : 0)
                            .offset(y: revealed || reduceMotion ? 0 : 14)
                            .animation(reduceMotion ? .easeOut(duration: 0.2)
                                                    : Motion.snappy.delay(0.5 + Double(index) * 0.12), value: revealed)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeading("Exercises")
                    VStack(spacing: 0) {
                        ForEach(workout.orderedExercises) { entry in
                            HStack(spacing: 12) {
                                ExerciseThumbnail(info: catalog[entry.exerciseID], size: 32)
                                Text(catalog.name(entry.exerciseID)).font(.system(size: TypeScale.size(15), weight: .medium)).foregroundStyle(Theme.chalk)
                                Spacer()
                                Text("\(entry.sets.count) set\(entry.sets.count == 1 ? "" : "s")")
                                    .font(.system(size: TypeScale.size(14)).monospacedDigit()).foregroundStyle(Theme.ash)
                            }
                            .padding(.vertical, 8)
                        }
                    }
                    .cardSurface(padding: 12)
                }
            }
            .padding(16)
        }
        .background(Theme.ink)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                Button {
                    share(star: star)
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(SecondaryButtonStyle(fill: false))
                .frame(width: 130)
                Button("Done") { dismiss() }
                    .buttonStyle(.primaryLarge)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .background(Theme.ink.opacity(0.9))
        }
        .onAppear { records = Stats.newRecords(in: workout, context: context) }
        .task {
            // Start once the sheet has settled; changes made while it's still presenting aren't animated.
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 450))
            revealed = true
            Haptics.celebrate()
            if !records.isEmpty {
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 200 : 900))
                Haptics.record()
            }
        }
    }

    /// Renders the share card to a PNG and opens the share sheet.
    private func share(star: ExerciseInfo?) {
        let image = star.flatMap { ThumbnailCache.shared.image(for: $0, catalog: catalog, points: 320, scale: 3) }
        // The posted image is a fixed design, the same whatever the reader's text size.
        let readerSize = TypeScale.category
        TypeScale.category = .large
        defer { TypeScale.category = readerSize }
        let card = WorkoutShareCard(workout: workout, figure: image, records: records,
                                    volume: unit.formatTotal(workout.volume(catalog, bodyweight: bodyweight)),
                                    exercises: workout.orderedExercises.map { catalog.name($0.exerciseID) })
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        guard let ui = renderer.uiImage, let data = ui.pngData() else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(workout.name).png")
        do {
            try data.write(to: url, options: .atomic)
            ShareSheet.present(url)
        } catch {}
    }

    private func tile(title: String, target: Double, format: @escaping (Double) -> String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            CountingText(value: revealed ? target : 0, format: format)
                .font(.number(24, .heavy))
                .foregroundStyle(Theme.chalk)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .animation(reduceMotion ? nil : .easeOut(duration: 1.1), value: revealed)
            Text(title).font(.system(size: TypeScale.size(13), weight: .medium)).foregroundStyle(Theme.ash)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

/// A number that counts towards its value when animated.
struct CountingText: View, Animatable {
    var value: Double
    let format: (Double) -> String

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(format(value))
    }
}

/// A 4:5 card for stories and posts: the figure on its stage, the workout, its totals and records.
struct WorkoutShareCard: View {
    let workout: Workout
    let figure: UIImage?
    let records: [PersonalRecord]
    let volume: String
    let exercises: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Theme.stageTop, Theme.stageFloor], startPoint: .top, endPoint: .bottom)
                if let figure {
                    Image(uiImage: figure).resizable().scaledToFit().padding(.top, 10)
                }
                HStack(spacing: 6) {
                    Circle().fill(Theme.signal).frame(width: 9, height: 9)
                    Text("Spotter").font(.system(size: TypeScale.size(14), weight: .heavy).width(.expanded)).foregroundStyle(Theme.chalk)
                }
                .padding(18)
            }
            .frame(height: 250)
            .clipped()

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(workout.startedAt.formatted(date: .long, time: .omitted))
                        .font(.system(size: TypeScale.size(13), weight: .semibold)).foregroundStyle(Theme.signalText)
                    Text(workout.name).font(.display(28, .heavy)).foregroundStyle(Theme.chalk).lineLimit(2)
                }
                HStack(alignment: .top, spacing: 0) {
                    stat(Durations.short(workout.duration), "time")
                    stat(volume, "lifted")
                    stat("\(workout.completedSets.count)", "sets")
                }
                if let record = records.first {
                    HStack(spacing: 8) {
                        Image(systemName: "trophy.fill").foregroundStyle(Theme.ink)
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 24, height: 24)
                            .background(Theme.signal, in: Circle())
                        Text(records.count == 1 ? "New record: \(record.kind.rawValue.lowercased())"
                                                : "\(records.count) new records")
                            .font(.system(size: TypeScale.size(14), weight: .semibold)).foregroundStyle(Theme.chalk)
                    }
                } else {
                    Text(exercises.prefix(4).joined(separator: ", ") + (exercises.count > 4 ? " and \(exercises.count - 4) more" : ""))
                        .font(.system(size: TypeScale.size(14))).foregroundStyle(Theme.ash).lineLimit(2)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
        }
        .frame(width: 360, height: 450)
        .background(Theme.stageFloor)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.number(20, .heavy)).foregroundStyle(Theme.chalk).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.system(size: TypeScale.size(12), weight: .medium)).foregroundStyle(Theme.ash)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
