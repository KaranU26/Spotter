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

    static let appGroup = "group.com.example.lift"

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

    /// Volume in the user's unit, rounded, e.g. "12.4k kg".
    var volumeText: String {
        let value = unit == "lb" ? volumeThisWeek * 2.2046226218 : volumeThisWeek
        if value >= 10_000 { return "\((value / 1000).formatted(.number.precision(.fractionLength(1))))k \(unit)" }
        return "\(Int(value.rounded()).formatted()) \(unit)"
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
