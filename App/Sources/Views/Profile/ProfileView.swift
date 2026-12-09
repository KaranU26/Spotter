import Charts
import SwiftData
import SwiftUI

struct ProfileView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Workout> { $0.endedAt != nil }, sort: \Workout.startedAt, order: .reverse)
    private var workouts: [Workout]
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @AppStorage("bodyweight") private var bodyweight = 0.0
    @State private var metric: Metric = .volume
    @Environment(DataRevision.self) private var revision
    @State private var summary: ProfileSummary?
    @State private var visible = false
    /// The key `summary` was last worked out for, so appearing doesn't compute it twice.
    @State private var computedKey: SummaryKey?
    /// The reference date the summary is worked out for; refreshed when the app returns or the day changes.
    @State private var now = Date.now
    @Environment(\.scenePhase) private var scenePhase

    /// What the summary depends on. Changing the metric isn't part of it.
    private struct SummaryKey: Hashable {
        var revision: Int
        var count: Int
        var bodyweight: Double
        var visible: Bool
        /// Start of the week containing the reference date, so a new week recomputes "this week".
        var weekStart: Date
    }

    private func makeKey(now: Date, visible: Bool) -> SummaryKey {
        SummaryKey(revision: revision.value, count: workouts.count, bodyweight: bodyweight, visible: visible,
                   weekStart: Stats.weekStart(now, calendar: .current))
    }

    private var summaryKey: SummaryKey { makeKey(now: now, visible: visible) }

    private func refreshSummary(for key: SummaryKey, now: Date) {
        summary = ProfileSummary(workouts, catalog: catalog, bodyweight: bodyweight, now: now)
        computedKey = key
    }

    enum Metric: String, CaseIterable { case volume = "Volume", workouts = "Workouts", duration = "Duration" }

    private func streakColumn(_ weeks: Int, label: String, lit: Bool) -> some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if lit {
                    Image(systemName: "flame.fill").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.signal)
                        .symbolEffect(.bounce, value: reduceMotion ? 0 : weeks)
                        .accessibilityHidden(true)
                }
                Text("\(weeks)").font(.number(34, .heavy)).foregroundStyle(Theme.chalk).contentTransition(.numericText())
                Text(weeks == 1 ? "week" : "weeks").font(.system(size: TypeScale.size(15), weight: .semibold)).foregroundStyle(Theme.ash)
            }
            Text(label).font(.system(size: TypeScale.size(14), weight: .medium)).foregroundStyle(Theme.ash)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        let summary = self.summary
        let weeks = summary?.weeks ?? []
        let thisWeek = weeks.last
        ScrollView {
            VStack(spacing: 16) {
                let streak = summary?.streak ?? 0
                let longest = summary?.longestStreak ?? 0
                VStack(alignment: .leading, spacing: 20) {
                    // Two calm columns, as in Lifesum's streak card: where you are, and your best.
                    HStack(spacing: 0) {
                        streakColumn(streak, label: "Current streak", lit: streak > 0)
                        Rectangle().fill(Theme.rule).frame(width: 1).padding(.vertical, 6)
                        streakColumn(longest, label: "Longest streak", lit: false)
                    }
                    .padding(.vertical, 18)
                    .background(Theme.iron, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    HStack(alignment: .top) {
                        StatTile(title: "Workouts", value: "\(summary?.workoutCount ?? 0)")
                        StatTile(title: "Lifted", value: unit.formatTotal(summary?.totalVolume ?? 0))
                        StatTile(title: "Time", value: Durations.short(summary?.totalDuration ?? 0))
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 4)

                Card {
                    HStack {
                        Text("Last 12 weeks").font(.display(17, .bold))
                        Spacer()
                    }
                    SegmentedTabs(options: Metric.allCases.map { ($0, $0.rawValue) }, selection: $metric, compact: true)
                    Chart(weeks) { week in
                        BarMark(x: .value("Week", week.start, unit: .weekOfYear), y: .value(metric.rawValue, value(week)),
                                width: .ratio(0.62))
                            .foregroundStyle(week.start == thisWeek?.start ? Theme.signal : Theme.chalk)
                            .clipShape(Capsule())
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
                    hubLink("Body", detail: latestWeight, systemImage: "figure.stand", route: .measurements)
                    Divider().padding(.leading, 52)
                    hubLink("Calendar", detail: nil, systemImage: "calendar", route: .calendar)
                    Divider().padding(.leading, 52)
                    hubLink("\(String(Calendar.current.component(.year, from: .now))) Recap", detail: nil, systemImage: "sparkles",
                            route: .yearRecap(Calendar.current.component(.year, from: .now)))
                    Divider().padding(.leading, 52)
                    hubLink("Settings", detail: nil, systemImage: "gearshape", route: .settings)
                }
                .background(Theme.iron, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            }
            .padding(16)
        }
        .background(Theme.ink)
        .navigationTitle("Profile")
        .routeDestinations()
        .onAppear {
            let current = Date.now
            now = current
            visible = true
            // The first frame shouldn't be empty, so work it out now rather than waiting for the task.
            if summary == nil { refreshSummary(for: makeKey(now: current, visible: true), now: current) }
        }
        .onDisappear { visible = false }
        .onChange(of: scenePhase) { _, phase in if phase == .active { now = .now } }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in now = .now }
        .task(id: summaryKey) {
            let key = summaryKey
            guard key.visible, key != computedKey else { return }
            refreshSummary(for: key, now: now)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route.settings) {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        }
    }

    private var latestWeight: String? {
        bodyweight > 0 ? MeasurementKind.weight.format(bodyweight, unit) : nil
    }

    private func hubLink(_ title: String, detail: String?, systemImage: String, route: Route) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Theme.chalk)
                    .frame(width: 24)
                Text(title).font(.system(size: TypeScale.size(16), weight: .medium)).foregroundStyle(Theme.chalk)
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
    @Environment(\.overlay) private var overlay
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @AppStorage("defaultRest") private var defaultRest = 90
    @AppStorage("bodyweight") private var bodyweight = 0.0
    @AppStorage("rpeEnabled") private var rpeEnabled = false
    @AppStorage(PlateMath.barKey) private var barWeight = PlateMath.defaultBar
    @AppStorage(HealthSync.enabledKey) private var healthEnabled = false
    @AppStorage(AppearanceMode.key) private var appearance: AppearanceMode = AppearanceMode.defaultValue
    @AppStorage(Haptics.enabledKey) private var hapticsEnabled = true
    /// Whether Start fresh has left earlier databases behind; then "delete" only means the current one.
    @State private var hasEarlierDatabases = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                RowGroup(title: "Look") {
                    ValueRow(title: "Appearance", icon: "circle.lefthalf.filled", value: appearance.title) {
                        overlay.choose("Appearance", subtitle: "Light is the studio look; dark suits a dim gym.",
                                       options: AppearanceMode.allCases.map { Choice($0, $0.title) }, selected: appearance,
                                       layout: .grid(columns: 3)) { appearance = $0 }
                    }
                }

                RowGroup(title: "Feel", footer: "Taps you feel when you press buttons, tick a set, finish resting, set a record and finish a workout.") {
                    PlainRow {
                        Toggle(isOn: Binding(get: { hapticsEnabled }, set: { on in
                            hapticsEnabled = on
                            if on { Haptics.setDone() }
                        })) {
                            Label { Text("Haptic feedback").font(.system(size: TypeScale.size(16), weight: .medium)) } icon: {
                                Image(systemName: "hand.tap").frame(width: 30)
                            }
                            .labelStyle(SettingsLabelStyle())
                        }
                        .toggleStyle(.lift)
                    }
                }

                RowGroup(title: "Units") {
                    ValueRow(title: "Weight", icon: "scalemass", value: unit == .kg ? "Kilograms" : "Pounds") {
                        overlay.choose("Weight unit", subtitle: "Everything you've logged converts automatically.",
                                       options: [Choice(WeightUnit.kg, "Kilograms", detail: "kg, km"),
                                                 Choice(WeightUnit.lb, "Pounds", detail: "lb, miles")],
                                       selected: unit, layout: .grid(columns: 2)) { unit = $0 }
                    }
                }

                RowGroup(title: "Body", footer: "Your latest weigh-in. It counts towards volume for bodyweight, weighted and assisted exercises like pull-ups and dips.") {
                    NavigationLink(value: Route.measurements) {
                        HStack(spacing: 12) {
                            Image(systemName: "figure.stand").font(.system(size: 15, weight: .semibold)).frame(width: 30)
                            Text("Body weight").font(.system(size: TypeScale.size(16), weight: .medium))
                            Spacer()
                            Text(bodyweight > 0 ? MeasurementKind.weight.format(bodyweight, unit) : "Not set")
                                .font(.system(size: TypeScale.size(16)).monospacedDigit()).foregroundStyle(Theme.ash)
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.ash)
                        }
                        .foregroundStyle(Theme.chalk)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 54)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                }

                RowGroup(title: "Logging", footer: "RPE adds a column for how hard each set felt (10 = nothing left). The bar weight is used by the plate and warm-up calculators.") {
                    ValueRow(title: "Default rest", icon: "timer", value: defaultRest == 0 ? "Off" : Durations.clock(defaultRest)) {
                        overlay.choose("Default rest timer", subtitle: "For exercises you add from now on.",
                                       options: ExerciseLogSection.restChoices, selected: defaultRest, layout: .grid(columns: 5)) { defaultRest = $0 }
                    }
                    PlainRow {
                        Toggle(isOn: $rpeEnabled) {
                            Label { Text("Track RPE").font(.system(size: TypeScale.size(16), weight: .medium)) } icon: {
                                Image(systemName: "gauge.with.dots.needle.67percent").frame(width: 30)
                            }
                            .labelStyle(SettingsLabelStyle())
                        }
                        .toggleStyle(.lift)
                    }
                    ValueRow(title: "Barbell", icon: "circle.grid.2x1",
                             value: PlateMath.bars(for: unit).first { abs($0.kg - PlateMath.bar(for: unit)) < 0.01 }?.label ?? "") {
                        overlay.choose("Barbell", options: PlateMath.bars(for: unit).map { Choice($0.kg, $0.label) },
                                       selected: PlateMath.bar(for: unit)) { barWeight = $0 }
                    }
                }

                if HealthSync.shared.isAvailable {
                    RowGroup(title: "Apple Health", footer: "Saves finished workouts and the weigh-ins you log here, and reads body weight from other apps and smart scales.") {
                        PlainRow {
                            Toggle(isOn: Binding(get: { healthEnabled }, set: setHealth)) {
                                Label { Text("Sync with Apple Health").font(.system(size: TypeScale.size(16), weight: .medium)) } icon: {
                                    Image(systemName: "heart.fill").frame(width: 30)
                                }
                                .labelStyle(SettingsLabelStyle())
                            }
                            .toggleStyle(.lift)
                        }
                    }
                }

                DataTransferSection()

                RowGroup(title: "Library") {
                    ValueRow(title: "Exercises", icon: "figure.strengthtraining.traditional", value: "\(catalog.exercises.count)", showsChevron: false) {}
                        .allowsHitTesting(false)
                    ValueRow(title: "Animations", icon: "cube", value: "Real-time 3D", showsChevron: false) {}
                        .allowsHitTesting(false)
                    if !catalog.archived.isEmpty {
                        NavigationLink(value: Route.archivedExercises) {
                            HStack(spacing: 12) {
                                Image(systemName: "archivebox").font(.system(size: 15, weight: .semibold)).frame(width: 30)
                                Text("Archived exercises").font(.system(size: TypeScale.size(16), weight: .medium))
                                Spacer()
                                Text("\(catalog.archived.count)")
                                    .font(.system(size: TypeScale.size(16)).monospacedDigit()).foregroundStyle(Theme.ash)
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.ash)
                            }
                            .foregroundStyle(Theme.chalk)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 54)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.pressable)
                    }
                }

                #if DEBUG
                RowGroup(title: "Developer") {
                    ValueRow(title: "Add sample history", icon: "wand.and.stars", value: "", showsChevron: false) {
                        SampleData.insert(into: context, catalog: catalog)
                        overlay.toast("Added six weeks of sample workouts")
                    }
                }
                #endif

                Button(hasEarlierDatabases ? "Clear current database" : "Delete all data") { confirmReset() }
                    .buttonStyle(PrimaryButtonStyle(fill: Theme.Plate.red.opacity(0.16), text: Theme.Plate.red))
            }
            .padding(16)
            .padding(.bottom, 24)
        }
        .background(Theme.ink)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .task { hasEarlierDatabases = !DatabaseLocation.earlierStores().isEmpty }
    }

    private func confirmReset() {
        let scoped = hasEarlierDatabases
        overlay.confirm(scoped ? "Clear the current database?" : "Delete all your data?",
                        message: scoped ? "Deletes everything in the current database. Earlier databases in Settings › Data are kept. This can't be undone."
                                        : "Every workout, routine, measurement, photo and custom exercise. This can't be undone.",
                        confirm: scoped ? "Clear current database" : "Delete everything", destructive: true) {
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
            overlay.toast(scoped ? "Current database cleared" : "All data deleted", icon: "trash")
        }
    }
}

/// Icon column plus title, matching ValueRow.
struct SettingsLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.icon.font(.system(size: TypeScale.size(15), weight: .semibold))
            configuration.title
        }
        .foregroundStyle(Theme.chalk)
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
                overlay.toast("Apple Health isn't available right now", icon: "exclamationmark")
                return
            }
            healthEnabled = true
            await HealthSync.shared.importBodyWeights(context: context)
            let pending = (try? context.fetchCount(FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil && $0.healthID == nil }))) ?? 0
            guard pending > 0 else { return }
            overlay.confirm("Add past workouts to Health?",
                            message: "You have \(pending) finished workout\(pending == 1 ? "" : "s") that aren't in Apple Health yet.",
                            confirm: "Add \(pending)", cancel: "Not now") {
                Task {
                    let saved = await HealthSync.shared.backfill(context: context)
                    overlay.toast("Added \(saved) workout\(saved == 1 ? "" : "s") to Apple Health", icon: "heart.fill")
                }
            }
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
