import Foundation

/// What the Home and Lock Screen widgets show. The app writes it to the shared app group
/// whenever something changes; the widget only reads it, so it never touches the database.
nonisolated struct WidgetSnapshot: Codable, Sendable {
    struct Day: Codable, Sendable, Hashable {
        var date: Date
        var trained: Bool
    }

    struct RoutineItem: Codable, Sendable, Hashable, Identifiable {
        var id: UUID
        var name: String
        var exercises: Int
    }

    struct LastWorkout: Codable, Sendable, Hashable {
        var name: String
        var date: Date
        var sets: Int
        var minutes: Int
    }

    var generated: Date
    var streak: Int
    var workoutsThisWeek: Int
    /// kg
    var volumeThisWeek: Double
    /// "kg" or "lb"
    var unit: String
    /// This calendar week, in the user's first-weekday order.
    var week: [Day]
    var last: LastWorkout?
    /// The routine started least recently.
    var upNext: RoutineItem?
    var activeWorkoutName: String?
    var activeSince: Date?
    /// Start of the week of the most recent finished workout. Lets the widget drop the streak once a week is missed.
    var lastTrainedWeekStart: Date?
    /// The week this snapshot's `week` and totals belong to, as wall-clock components in the writer's calendar.
    /// Optional so snapshot files written by older builds still decode.
    var weekKey: String?

    static let appGroup = "group.com.kubhi.spotter"

    static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("widget.json")
    }

    static func load() -> WidgetSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }

    func save() {
        guard let url = Self.fileURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(self).write(to: url, options: .atomic)
    }

    /// "2026-W49": the week-of-year components of `date` in `calendar`. Compared as text, so a reader in another time
    /// zone sees the same wall-clock week the writer did.
    nonisolated static func weekKey(for date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return "\(parts.yearForWeekOfYear ?? 0)-W\(parts.weekOfYear ?? 0)"
    }

    /// Volume in the user's unit, rounded, e.g. "12.4k kg".
    var volumeText: String {
        let value = unit == "lb" ? volumeThisWeek * 2.2046226218 : volumeThisWeek
        if value >= 10_000 { return "\((value / 1000).formatted(.number.precision(.fractionLength(1))))k \(unit)" }
        return "\(Int(value.rounded()).formatted()) \(unit)"
    }

    /// What the widget shows when the app hasn't written anything yet: no streak, an untrained week, no workouts.
    static func empty(now: Date = .now, calendar: Calendar = .current) -> WidgetSnapshot {
        let unit = UserDefaults(suiteName: appGroup)?.string(forKey: "weightUnit") ?? "kg"
        let start = Self.weekStart(now, calendar: calendar)
        let week = (0..<7).map { i in
            Day(date: calendar.date(byAdding: .day, value: i, to: start) ?? start, trained: false)
        }
        return WidgetSnapshot(generated: now, streak: 0, workoutsThisWeek: 0, volumeThisWeek: 0, unit: unit, week: week,
                              last: nil, upNext: nil, activeWorkoutName: nil, activeSince: nil,
                              weekKey: weekKey(for: now, calendar: calendar))
    }

    /// Same definition as `Stats.weekStart`, which this file can't use because the widget extension compiles it too.
    private static func weekStart(_ date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    /// If the week has changed since the app last wrote this, start a fresh week. The streak survives only when the
    /// last workout (`last.date`, its start time, else the stored week marker) is in the reader's previous week or later; otherwise a week
    /// has been missed and it resets.
    ///
    /// A snapshot with a `weekKey` is compared by wall-clock week instead of by its stored dates, so flying to another
    /// time zone mid-week keeps the totals; the week's days are then rebuilt as the reader's local days.
    nonisolated func rolledOver(to now: Date, calendar: Calendar = .current) -> WidgetSnapshot {
        let key = Self.weekKey(for: now, calendar: calendar)
        guard let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return self }
        if weekKey == key {
            var copy = self
            copy.week = (0..<7).compactMap { i in
                calendar.date(byAdding: .day, value: i, to: start)
                    .map { Day(date: $0, trained: i < week.count ? week[i].trained : false) }
            }
            return copy
        }
        if weekKey == nil {
            guard let first = week.first?.date, !calendar.isDate(first, equalTo: now, toGranularity: .weekOfYear) else { return self }
        }
        var copy = self
        if weekKey != nil { copy.weekKey = key }
        copy.week = (0..<7).compactMap { i in calendar.date(byAdding: .day, value: i, to: start).map { Day(date: $0, trained: false) } }
        copy.workoutsThisWeek = 0
        copy.volumeThisWeek = 0
        let previous = Self.weekStart(calendar.date(byAdding: .day, value: -1, to: start) ?? start, calendar: calendar)
        // Decided in the reader's calendar from the real workout time, so a time-zone change can't shift a workout across
        // a week boundary the wrong way. The stored week marker is only a fallback for snapshots without `last`.
        let trained = last?.date ?? lastTrainedWeekStart
        if (trained ?? .distantPast) < previous { copy.streak = 0 }
        return copy
    }

    static var placeholder: WidgetSnapshot {
        let calendar = Calendar.current
        let start = calendar.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        let week = (0..<7).map { i in
            Day(date: calendar.date(byAdding: .day, value: i, to: start) ?? start, trained: [0, 2, 4].contains(i))
        }
        return WidgetSnapshot(generated: .now, streak: 6, workoutsThisWeek: 3, volumeThisWeek: 18_450, unit: "kg", week: week,
                              last: LastWorkout(name: "Push Day", date: .now.addingTimeInterval(-86_400), sets: 18, minutes: 58),
                              upNext: RoutineItem(id: UUID(), name: "Pull Day", exercises: 5),
                              activeWorkoutName: nil, activeSince: nil)
    }
}

/// Deep links the widgets use to open the app.
nonisolated enum LiftLink {
    static let scheme = "lift"

    /// Opens the app on the workout tab (or the workout in progress).
    static let open = URL(string: "lift://open")!

    /// Starts a routine, or an empty workout when `routine` is nil.
    static func start(routine: UUID?) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "start"
        if let routine { components.queryItems = [URLQueryItem(name: "routine", value: routine.uuidString)] }
        return components.url!
    }
}
