import Charts
import SwiftData
import SwiftUI

struct ProfileView: View {
    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Workout> { $0.endedAt != nil }, sort: \Workout.startedAt, order: .reverse)
    private var workouts: [Workout]
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @AppStorage("bodyweight") private var bodyweight = 0.0
    @State private var metric: Metric = .volume

    enum Metric: String, CaseIterable { case volume = "Volume", workouts = "Workouts", duration = "Duration" }

    var body: some View {
        let weeks = Stats.weeks(workouts) { $0.volume(catalog, bodyweight: bodyweight) }
        let thisWeek = weeks.last
        ScrollView {
            VStack(spacing: 16) {
                Card {
                    HStack {
                        StatTile(title: "Workouts", value: "\(workouts.count)")
                        StatTile(title: "This week", value: "\(thisWeek?.workouts ?? 0)")
                        StatTile(title: "Week streak", value: "\(Stats.streak(workouts))", systemImage: "flame.fill")
                    }
                    Divider()
                    HStack {
                        StatTile(title: "Total volume", value: unit.formatTotal(workouts.reduce(0) { $0 + $1.volume(catalog, bodyweight: bodyweight) }))
                        StatTile(title: "Time trained", value: Durations.short(workouts.reduce(0) { $0 + $1.duration }))
                    }
                }

                Card {
                    HStack {
                        Text("Last 12 weeks").font(.headline)
                        Spacer()
                        Picker("Metric", selection: $metric) {
                            ForEach(Metric.allCases, id: \.self) { Text($0.rawValue) }
                        }
                        .pickerStyle(.menu)
                    }
                    Chart(weeks) { week in
                        BarMark(x: .value("Week", week.start, unit: .weekOfYear), y: .value(metric.rawValue, value(week)))
                            .foregroundStyle(Theme.accent.gradient)
                            .cornerRadius(4)
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .weekOfYear, count: 3)) { _ in
                            AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                        }
                    }
                    .frame(height: 180)
                }

                MuscleMapCard()

                VStack(spacing: 0) {
                    hubLink("Body", detail: latestWeight, systemImage: "figure.stand") { MeasurementsView() }
                    Divider().padding(.leading, 52)
                    hubLink("Calendar", detail: nil, systemImage: "calendar") { CalendarView() }
                    Divider().padding(.leading, 52)
                    hubLink("\(String(Calendar.current.component(.year, from: .now))) Recap", detail: nil, systemImage: "sparkles") {
                        YearRecapView(year: Calendar.current.component(.year, from: .now))
                    }
                    Divider().padding(.leading, 52)
                    hubLink("Settings", detail: nil, systemImage: "gearshape") { SettingsView() }
                }
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle("Profile")
        .navigationDestination(for: ExerciseInfo.self) { ExerciseDetailView(info: $0) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    SettingsView()
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        }
    }

    private var latestWeight: String? {
        bodyweight > 0 ? MeasurementKind.weight.format(bodyweight, unit) : nil
    }

    private func hubLink<Destination: View>(_ title: String, detail: String?, systemImage: String,
                                            @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 24)
                Text(title)
                Spacer()
                if let detail { Text(detail).foregroundStyle(.secondary).monospacedDigit() }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func value(_ week: Stats.Week) -> Double {
        switch metric {
        case .volume: unit.fromKg(week.volume)
        case .workouts: Double(week.workouts)
        case .duration: week.duration / 3600
        }
    }
}

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(WorkoutSession.self) private var session
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @AppStorage("defaultRest") private var defaultRest = 90
    @AppStorage("bodyweight") private var bodyweight = 0.0
    @AppStorage("rpeEnabled") private var rpeEnabled = false
    @AppStorage(PlateMath.barKey) private var barWeight = PlateMath.defaultBar
    @State private var confirmReset = false
    @AppStorage(HealthSync.enabledKey) private var healthEnabled = false
    @State private var offerBackfill = 0
    @State private var healthMessage: String?

    var body: some View {
        Form {
            Section("Units") {
                Picker("Weight", selection: $unit) {
                    Text("Kilograms (kg)").tag(WeightUnit.kg)
                    Text("Pounds (lb)").tag(WeightUnit.lb)
                }
            }
            Section {
                NavigationLink {
                    MeasurementsView()
                } label: {
                    LabeledContent("Body weight", value: bodyweight > 0 ? MeasurementKind.weight.format(bodyweight, unit) : "Not set")
                }
            } footer: {
                Text("Your latest weigh-in. It counts towards volume for bodyweight, weighted and assisted exercises like pull-ups and dips.")
            }
            Section {
                Picker("Default rest timer", selection: $defaultRest) {
                    ForEach(ExerciseLogSection.restOptions, id: \.self) { s in
                        Text(s == 0 ? "Off" : Durations.clock(s)).tag(s)
                    }
                }
                Toggle("Track RPE", isOn: $rpeEnabled)
                Picker("Barbell weight", selection: Binding(get: { PlateMath.bar(for: unit) }, set: { barWeight = $0 })) {
                    ForEach(PlateMath.bars(for: unit), id: \.kg) { bar in
                        Text(bar.label).tag(bar.kg)
                    }
                }
            } header: {
                Text("Logging")
            } footer: {
                Text("RPE adds a column for how hard each set felt (10 = nothing left). The barbell weight is used by the plate and warm-up calculators.")
            }
            if HealthSync.shared.isAvailable {
                Section {
                    Toggle("Sync with Apple Health", isOn: Binding(get: { healthEnabled }, set: setHealth))
                } header: {
                    Text("Apple Health")
                } footer: {
                    Text("Saves finished workouts and the weigh-ins you log here, and reads body weight from other apps and smart scales.")
                }
            }
            DataTransferSection()
            Section("Library") {
                LabeledContent("Exercises", value: "\(catalog.exercises.count)")
                LabeledContent("Animations", value: "Real-time 3D, drawn on device")
            }
            #if DEBUG
            Section("Developer") {
                Button("Add sample history") { SampleData.insert(into: context, catalog: catalog) }
            }
            #endif
            Section {
                Button("Delete All Data", role: .destructive) { confirmReset = true }
            }
        }
        .navigationTitle("Settings")
        .alert("Add past workouts to Health?", isPresented: Binding(get: { offerBackfill > 0 }, set: { if !$0 { offerBackfill = 0 } })) {
            Button("Not Now", role: .cancel) {}
            Button("Add \(offerBackfill)") {
                Task {
                    let saved = await HealthSync.shared.backfill(context: context)
                    healthMessage = "Added \(saved) workout\(saved == 1 ? "" : "s") to Apple Health."
                }
            }
        } message: {
            Text("You have \(offerBackfill) finished workout\(offerBackfill == 1 ? "" : "s") that aren't in Apple Health yet.")
        }
        .alert(healthMessage ?? "", isPresented: Binding(get: { healthMessage != nil }, set: { if !$0 { healthMessage = nil } })) {
            Button("OK") {}
        }
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { dismissKeyboard() }
            }
        }
        .alert("Delete all your data?", isPresented: $confirmReset) {
            Button("Cancel", role: .cancel) {}
            Button("Delete Everything", role: .destructive) {
                session.discard()
                try? context.delete(model: Workout.self)
                try? context.delete(model: Routine.self)
                try? context.delete(model: BodyMeasurement.self)
                try? context.delete(model: ProgressPhoto.self)
                try? context.delete(model: CustomExercise.self)
                UserDefaults.standard.removeObject(forKey: BodyWeight.key)
                UserDefaults.standard.removeObject(forKey: RoutineFolders.key)
                context.saveOrLog()
                catalog.reloadCustom(from: context)
            }
        } message: {
            Text("This can't be undone.")
        }
    }
}

extension SettingsView {
    /// Turning on asks Health for permission, imports weigh-ins and offers to add past workouts.
    func setHealth(_ on: Bool) {
        guard on else {
            healthEnabled = false
            return
        }
        Task {
            guard await HealthSync.shared.requestAuthorization() else {
                healthMessage = "Apple Health isn't available right now."
                return
            }
            healthEnabled = true
            await HealthSync.shared.importBodyWeights(context: context)
            let pending = (try? context.fetchCount(FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil && $0.healthID == nil }))) ?? 0
            offerBackfill = pending
        }
    }
}

#if DEBUG
/// Six weeks of push/pull/legs with gentle progression, for trying out charts and records.
enum SampleData {
    static func insert(into context: ModelContext, catalog: ExerciseCatalog) {
        let plans: [(String, [(String, Double, Int)])] = [
            ("Push", [("bench-press", 60, 8), ("incline-dumbbell-press", 22, 10), ("overhead-press", 40, 8), ("lateral-raise", 8, 15), ("triceps-pushdown", 25, 12)]),
            ("Pull", [("deadlift", 100, 5), ("pull-up", 0, 8), ("barbell-row", 60, 8), ("face-pull", 20, 15), ("dumbbell-curl", 12, 10)]),
            ("Legs", [("back-squat", 80, 6), ("romanian-deadlift", 70, 8), ("leg-press", 140, 10), ("seated-leg-curl", 40, 12), ("standing-calf-raise", 20, 15), ("plank", 0, 0)]),
        ]
        let calendar = Calendar.current
        var day = calendar.date(byAdding: .day, value: -42, to: .now) ?? .now
        var session = 0
        while day < calendar.date(byAdding: .day, value: -1, to: .now) ?? .now {
            let (name, exercises) = plans[session % plans.count]
            let progress = Double(session / plans.count)
            let start = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day) ?? day
            let workout = Workout(name: name, startedAt: start)
            workout.endedAt = start.addingTimeInterval(60 * Double(55 + session % 4 * 5))
            var order = 0
            for (id, base, reps) in exercises {
                guard let info = catalog[id] else { continue }
                let entry = WorkoutExercise(exerciseID: id, order: order, restSeconds: 90)
                for s in 0..<3 {
                    let set = WorkoutSet(order: s)
                    switch info.tracking {
                    case .duration: set.seconds = 45 + Int(progress) * 5
                    case .reps, .assistedReps: set.reps = reps + Int(progress) - s
                    case .distanceDuration:
                        set.distance = 2000
                        set.seconds = 540 - Int(progress) * 10
                    case .weightReps, .weightedReps:
                        set.weight = base > 0 ? base + progress * 2.5 : nil
                        set.reps = reps - (s == 2 ? 1 : 0)
                    }
                    set.completed = true
                    set.rpe = info.tracking == .weightReps ? [7, 7.5, 8.5][s] : nil
                    set.completedAt = start.addingTimeInterval(Double(order * 600 + s * 150))
                    entry.sets.append(set)
                }
                workout.exercises.append(entry)
                order += 1
            }
            context.insert(workout)
            session += 1
            day = calendar.date(byAdding: .day, value: session % 3 == 0 ? 3 : 2, to: day) ?? day
        }
        // Weekly weigh-ins drifting down, plus waist and arm measurements.
        for week in 0..<7 {
            let date = calendar.date(byAdding: .day, value: -7 * (6 - week), to: .now) ?? .now
            context.insert(BodyMeasurement(date: date, kind: .weight, value: 82.4 - Double(week) * 0.35))
            if week % 3 == 0 {
                context.insert(BodyMeasurement(date: date, kind: .waist, value: 86 - Double(week) * 0.4))
                context.insert(BodyMeasurement(date: date, kind: .leftArm, value: 37 + Double(week) * 0.1))
            }
        }
        context.saveOrLog()
        BodyWeight.sync(context)
    }
}
#endif
