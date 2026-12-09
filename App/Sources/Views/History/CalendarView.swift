import Charts
import SwiftData
import SwiftUI

/// Totals for any set of workouts: a month, a year.
struct Recap {
    var workouts: Int = 0
    var duration: TimeInterval = 0
    var volume: Double = 0
    var sets: Int = 0
    /// Exercises with a new personal record.
    var records: Int = 0
    /// Exercise id → completed working sets, most first.
    var topExercises: [(id: String, sets: Int)] = []
    var topGroup: MuscleGroup?
    var activeDays: Int = 0

    @MainActor
    /// `history` is every finished workout; pass it to count records (one in-memory pass, no fetches).
    init(_ workouts: [Workout], catalog: ExerciseCatalog, bodyweight: Double, history: [Workout]? = nil) {
        let finished = workouts.filter(\.isFinished)
        self.workouts = finished.count
        duration = finished.reduce(0) { $0 + $1.duration }
        volume = finished.reduce(0) { $0 + $1.volume(catalog, bodyweight: bodyweight) }
        var perExercise: [String: Int] = [:]
        var perGroup: [MuscleGroup: Int] = [:]
        for workout in finished {
            for entry in workout.exercises {
                let n = entry.sets.filter { $0.completed && $0.kind != .warmup }.count
                sets += n
                perExercise[entry.exerciseID, default: 0] += n
                if let info = catalog[entry.exerciseID] { perGroup[info.group, default: 0] += n }
            }
        }
        // Exercises that set a new best at least once, not every record type on every day.
        records = history.map { Stats.improvedExercises(in: finished, history: $0, tracking: { catalog[$0]?.tracking ?? .weightReps }).count } ?? 0
        topExercises = perExercise.sorted { $0.value > $1.value }.prefix(3).map { ($0.key, $0.value) }
        topGroup = perGroup.max { $0.value < $1.value }?.key
        activeDays = Set(finished.map { Calendar.current.startOfDay(for: $0.startedAt) }).count
    }
}

extension Recap {
    /// The stretch of the previous month to compare `month` with. For the month containing `now`, the same days of last month:
    /// from its first day up to the end of the day matching today's day of the month, clamped to the month's end. For a
    /// finished month, the whole previous month.
    static func comparisonWindow(for month: Date, now: Date, calendar: Calendar = .current) -> DateInterval? {
        guard let thisMonth = calendar.dateInterval(of: .month, for: month),
              let previousStart = calendar.date(byAdding: .month, value: -1, to: thisMonth.start),
              let previous = calendar.dateInterval(of: .month, for: previousStart) else { return nil }
        guard calendar.isDate(month, equalTo: now, toGranularity: .month) else { return previous }
        let days = calendar.range(of: .day, in: .month, for: previous.start)?.count ?? 31
        let day = min(calendar.component(.day, from: now), days)
        guard let lastDay = calendar.date(byAdding: .day, value: day - 1, to: previous.start),
              let end = calendar.dateInterval(of: .day, for: lastDay)?.end else { return previous }
        return DateInterval(start: previous.start, end: end)
    }
}

/// A month's recap and the one it is compared with, worked out once per data change.
struct MonthRecaps {
    var month: Date
    var current: Recap
    var previous: Recap
}

/// What the month recap depends on. Tapping a day isn't part of it.
private struct RecapKey: Hashable {
    var month: Date
    var revision: Int
    var count: Int
    var bodyweight: Double
    /// Start of today, because "the same days last month" moves with the date.
    var day: Date
}

/// Month grid with a dot on every training day, the chosen day's workouts and a month recap.
struct CalendarView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Workout> { $0.endedAt != nil }, sort: \Workout.startedAt)
    private var workouts: [Workout]
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @AppStorage(BodyWeight.key) private var bodyweight = 0.0

    @State private var month = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now
    @State private var selectedDay: Date?
    @State private var recaps: MonthRecaps?
    /// The reference date for the recap; refreshed when the app returns or the day changes.
    @State private var now = Date.now
    @Environment(\.scenePhase) private var scenePhase
    @Environment(DataRevision.self) private var revision

    private let calendar = Calendar.current

    private func computeRecaps() -> MonthRecaps {
        let monthWorkouts = workouts.filter { calendar.isDate($0.startedAt, equalTo: month, toGranularity: .month) }
        let window = Recap.comparisonWindow(for: month, now: now, calendar: calendar)
        let previousWorkouts = window.map { window in workouts.filter { $0.startedAt >= window.start && $0.startedAt < window.end } } ?? []
        return MonthRecaps(month: month,
                           current: Recap(monthWorkouts, catalog: catalog, bodyweight: bodyweight, history: workouts),
                           previous: Recap(previousWorkouts, catalog: catalog, bodyweight: bodyweight))
    }

    var body: some View {
        let monthWorkouts = workouts.filter { calendar.isDate($0.startedAt, equalTo: month, toGranularity: .month) }
        let byDay = Dictionary(grouping: monthWorkouts) { calendar.startOfDay(for: $0.startedAt) }
        // A recap worked out for another month isn't shown against this one.
        let shown = recaps?.month == month ? recaps : nil
        ScrollView {
            VStack(spacing: 16) {
                Card {
                    header
                    grid(byDay: byDay)
                }
                if let day = selectedDay, let dayWorkouts = byDay[day] {
                    VStack(alignment: .leading, spacing: 8) {
                        Color.clear.frame(height: 0).frame(maxWidth: .infinity)
                        Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                            .font(.headline)
                            .padding(.horizontal, 4)
                        ForEach(dayWorkouts) { workout in
                            NavigationLink(value: workout) {
                                WorkoutCard(workout: workout)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(16)
                                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                MonthRecapCard(month: month, recap: shown?.current, previous: shown?.previous,
                               partial: calendar.isDate(month, equalTo: .now, toGranularity: .month))
            }
            .padding(16)
        }
        .onAppear { now = .now }
        .onChange(of: scenePhase) { _, phase in if phase == .active { now = .now } }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in now = .now }
        .task(id: RecapKey(month: month, revision: revision.value, count: workouts.count, bodyweight: bodyweight,
                           day: calendar.startOfDay(for: now))) {
            recaps = computeRecaps()
        }
        .background(Theme.background)
        .navigationTitle("Calendar")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route.yearRecap(calendar.component(.year, from: month))) {
                    Text("\(String(calendar.component(.year, from: month))) Recap")
                }
            }
        }
    }

    private var header: some View {
        HStack {
            Button {
                shift(-1)
            } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Previous month")
            Spacer()
            Text(month.formatted(.dateTime.month(.wide).year())).font(.headline)
            Spacer()
            Button {
                shift(1)
            } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Next month")
            .disabled(calendar.isDate(month, equalTo: .now, toGranularity: .month))
        }
    }

    private func shift(_ months: Int) {
        if let next = calendar.date(byAdding: .month, value: months, to: month) {
            withAnimation(Motion.response(reduceMotion)) {
                month = next
                selectedDay = nil
            }
        }
    }

    private func grid(byDay: [Date: [Workout]]) -> some View {
        let days = calendar.range(of: .day, in: .month, for: month)?.count ?? 30
        let firstWeekday = calendar.component(.weekday, from: month)
        let leading = (firstWeekday - calendar.firstWeekday + 7) % 7
        let symbols = Array(calendar.veryShortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1)...]
                            + calendar.veryShortStandaloneWeekdaySymbols[..<(calendar.firstWeekday - 1)])
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        // One ForEach with its own ID per kind of cell: separate Int-keyed ForEachs (weekday 0–6, blank 0–1, day 1–31)
        // collide inside a LazyVGrid, and the grid drops the clashing days.
        let cells: [CalendarCell] = symbols.indices.map(CalendarCell.weekday) + (0..<leading).map(CalendarCell.blank)
            + (1...days).map(CalendarCell.day)
        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach(cells, id: \.self) { cell in
                switch cell {
                case .weekday(let i):
                    Text(symbols[i]).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                case .blank:
                    Color.clear.frame(height: 40)
                case .day(let d):
                    dayCell(d, byDay: byDay)
                }
            }
        }
    }

    private func dayCell(_ d: Int, byDay: [Date: [Workout]]) -> some View {
        let date = calendar.date(byAdding: .day, value: d - 1, to: month) ?? month
        let trained = byDay[date] != nil
        let isToday = calendar.isDateInToday(date)
        let isSelected = selectedDay == date
        return Button {
            selectedDay = trained ? date : nil
        } label: {
            VStack(spacing: 3) {
                Text("\(d)")
                    .font(.subheadline.weight(trained ? .bold : .regular).monospacedDigit())
                    .foregroundStyle(trained ? Theme.chalk : isToday ? Theme.signalText : Theme.ash)
                Circle()
                    .fill(trained ? Theme.accent : .clear)
                    .frame(width: 5, height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(isSelected ? Theme.accent.opacity(0.3) : trained ? Theme.accent.opacity(0.14) : .clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isToday ? Theme.accent.opacity(0.6) : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A cell of the month grid.
private enum CalendarCell: Hashable {
    case weekday(Int)
    case blank(Int)
    case day(Int)
}

struct MonthRecapCard: View {
    let month: Date
    /// Nil until it has been worked out.
    let recap: Recap?
    let previous: Recap?
    /// True when `month` is the current month, so `previous` covers only the same days of last month.
    let partial: Bool

    @Environment(ExerciseCatalog.self) private var catalog
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg

    var body: some View {
        Card {
            Text("\(month.formatted(.dateTime.month(.wide))) recap").font(.headline)
            if let recap, let previous {
                content(recap, before: previous)
            }
        }
    }

    @ViewBuilder
    private func content(_ recap: Recap, before: Recap) -> some View {
        if recap.workouts == 0 {
            Text("No workouts this month.").font(.subheadline).foregroundStyle(.secondary)
        } else {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                GridRow {
                    StatTile(title: "Workouts", value: "\(recap.workouts)")
                    StatTile(title: "Time", value: Durations.short(recap.duration))
                    StatTile(title: "PRs", value: "\(recap.records)", systemImage: "trophy")
                }
                GridRow {
                    StatTile(title: "Volume", value: unit.formatTotal(recap.volume))
                    StatTile(title: "Sets", value: "\(recap.sets)")
                    StatTile(title: "Focus", value: recap.topGroup?.title ?? "–")
                }
            }
            if before.workouts > 0, before.volume > 0 {
                let change = (recap.volume - before.volume) / before.volume
                Label("\(change >= 0 ? "+" : "")\(Int((change * 100).rounded()))% volume vs \(partial ? "same days last month" : "last month")",
                      systemImage: change >= 0 ? "arrow.up.right" : "arrow.down.right")
                    .font(.subheadline)
                    .foregroundStyle(change >= 0 ? Theme.positiveText : Theme.ash)
            }
            if !recap.topExercises.isEmpty {
                Divider()
                Text("Most trained").font(.subheadline.weight(.semibold))
                ForEach(recap.topExercises, id: \.id) { item in
                    HStack(spacing: 10) {
                        ExerciseThumbnail(info: catalog[item.id], size: 32)
                        Text(catalog.name(item.id)).font(.subheadline)
                        Spacer()
                        Text("\(item.sets) sets").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

/// What the year recap shows, worked out once per data change.
private struct YearData {
    var recap: Recap
    var perMonth: [(month: Date, count: Int)]
    /// Heaviest weight in kg for each favourite exercise, where it has one. Formatting happens in the row.
    var heaviest: [String: Double]
}

private struct YearKey: Hashable {
    var year: Int
    var revision: Int
    var count: Int
    var bodyweight: Double
}

/// A year at a glance: totals, workouts per month, favourite exercises and best lifts.
struct YearRecapView: View {
    let year: Int

    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Workout> { $0.endedAt != nil }, sort: \Workout.startedAt)
    private var allWorkouts: [Workout]
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @AppStorage(BodyWeight.key) private var bodyweight = 0.0
    @Environment(DataRevision.self) private var revision
    @State private var data: YearData?

    private func compute() -> YearData {
        let calendar = Calendar.current
        let workouts = allWorkouts.filter { calendar.component(.year, from: $0.startedAt) == year }
        let perMonth = (1...12).map { m in
            (month: calendar.date(from: DateComponents(year: year, month: m, day: 1)) ?? .now,
             count: workouts.filter { calendar.component(.month, from: $0.startedAt) == m }.count)
        }
        let recap = Recap(workouts, catalog: catalog, bodyweight: bodyweight, history: allWorkouts)
        var heaviest: [String: Double] = [:]
        for item in recap.topExercises {
            let records = ExerciseRecords(sets: workouts.flatMap(\.exercises).filter { $0.exerciseID == item.id }.flatMap(\.sets),
                                          tracking: catalog[item.id]?.tracking ?? .weightReps)
            if let best = records.heaviest { heaviest[item.id] = best }
        }
        return YearData(recap: recap, perMonth: perMonth, heaviest: heaviest)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let data {
                    content(data)
                } else {
                    Card { Text(String(year)).font(.largeTitle.bold()) }
                }
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle("\(String(year)) Recap")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: YearKey(year: year, revision: revision.value, count: allWorkouts.count, bodyweight: bodyweight)) {
            data = compute()
        }
    }

    @ViewBuilder
    private func content(_ data: YearData) -> some View {
        let recap = data.recap
        let perMonth = data.perMonth
        Group {
            Card {
                Text(String(year)).font(.largeTitle.bold())
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                    GridRow {
                        StatTile(title: "Workouts", value: "\(recap.workouts)")
                        StatTile(title: "Training days", value: "\(recap.activeDays)")
                        StatTile(title: "PRs", value: "\(recap.records)", systemImage: "trophy")
                    }
                    GridRow {
                        StatTile(title: "Volume", value: unit.formatTotal(recap.volume))
                        StatTile(title: "Time", value: Durations.short(recap.duration))
                        StatTile(title: "Sets", value: "\(recap.sets)")
                    }
                }
            }
            Card {
                Text("Workouts per month").font(.headline)
                Chart(perMonth, id: \.month) { item in
                    BarMark(x: .value("Month", item.month, unit: .month), y: .value("Workouts", item.count))
                        .foregroundStyle(Theme.accent.gradient)
                        .cornerRadius(3)
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .month)) { _ in
                        AxisValueLabel(format: .dateTime.month(.narrow))
                    }
                }
                .frame(height: 160)
            }
            if !recap.topExercises.isEmpty {
                Card {
                    Text("Favourite exercises").font(.headline)
                    ForEach(recap.topExercises, id: \.id) { item in
                        HStack(spacing: 10) {
                            ExerciseThumbnail(info: catalog[item.id], size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(catalog.name(item.id)).font(.subheadline.weight(.semibold))
                                Text("\(item.sets) sets").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let heaviest = data.heaviest[item.id] {
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(unit.format(heaviest)).font(.subheadline.monospacedDigit())
                                    Text("heaviest").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
