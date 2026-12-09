import Foundation
import SwiftData

// MARK: - CSV

/// RFC 4180 style CSV: quoted fields, doubled quotes, newlines inside quotes.
enum CSV {
    static func parse(_ text: String, delimiter: Character = ",") -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var chars = text.makeIterator()
        var pending: Character? = nil

        func next() -> Character? {
            if let p = pending { pending = nil; return p }
            return chars.next()
        }

        while let c = next() {
            if inQuotes {
                if c == "\"" {
                    if let following = next() {
                        if following == "\"" { field.append("\"") } else { inQuotes = false; pending = following }
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(c)
                }
            } else if c == "\"" && field.isEmpty {
                inQuotes = true
            } else if c == delimiter {
                row.append(field)
                field = ""
            } else if c == "\n" || c == "\r\n" || c == "\r" {
                row.append(field)
                field = ""
                if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
                row = []
            } else {
                field.append(c)
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    static func encode(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map { field in
                // Scalars, not Characters: "\r\n" is one Character and would otherwise slip past the check.
                field.unicodeScalars.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" })
                    ? "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                    : field
            }.joined(separator: ",")
        }.joined(separator: "\n") + "\n"
    }

    /// Comma or semicolon, whichever the header line uses more.
    static func delimiter(for text: String) -> Character {
        let header = text.prefix { $0 != "\n" && $0 != "\r" }
        return header.filter { $0 == ";" }.count > header.filter { $0 == "," }.count ? ";" : ","
    }
}

// MARK: - Export

/// Keeps text a spreadsheet would run as a formula from doing so, reversibly.
enum CSVText {
    private static let triggers: Set<Unicode.Scalar> = ["=", "+", "-", "@", "\t", "\r"]

    /// Prefixes text that a spreadsheet would run as a formula (=, +, -, @, tab, CR) with an apostrophe. Text that already
    /// starts with an apostrophe gets one more, so `unescape` can tell it from escaped text. Works on scalars because
    /// "\r\n" is a single Character.
    static func escape(_ text: String) -> String {
        guard let first = text.unicodeScalars.first, triggers.contains(first) || first == "'" else { return text }
        return "'" + text
    }

    /// Reads a text column as written. An escaped value is unescaped and kept verbatim (it may be only a tab); anything
    /// else is trimmed as before.
    static func importText(_ raw: String) -> String {
        let unescaped = unescape(raw)
        return unescaped != raw ? unescaped : raw.trimmingCharacters(in: .whitespaces)
    }

    /// Undoes `escape`: drops one leading apostrophe when it's followed by another apostrophe or a trigger character.
    static func unescape(_ text: String) -> String {
        var scalars = text.unicodeScalars
        guard scalars.first == "'", let second = scalars.dropFirst().first, second == "'" || triggers.contains(second) else { return text }
        scalars.removeFirst()
        return String(scalars)
    }
}

/// One row per set, in the same column layout as Hevy's CSV export so other apps can read it.
/// Weights in kg and distances in km regardless of the display unit; times are ISO 8601.
enum WorkoutExporter {
    static let header = ["title", "start_time", "end_time", "description", "exercise_title", "superset_id", "exercise_notes",
                         "set_index", "set_type", "weight_kg", "reps", "distance_km", "duration_seconds", "rpe"]

    @MainActor
    static func csv(_ workouts: [Workout], catalog: ExerciseCatalog) -> String {
        let iso = ISO8601DateFormatter()
        var rows = [header]
        for workout in workouts.filter(\.isFinished).sorted(by: { $0.startedAt < $1.startedAt }) {
            let start = iso.string(from: workout.startedAt)
            let end = workout.endedAt.map(iso.string) ?? start
            for entry in workout.orderedExercises {
                for (i, set) in entry.orderedSets.enumerated() where set.completed {
                    rows.append([
                        CSVText.escape(workout.name), start, end, CSVText.escape(workout.notes),
                        CSVText.escape(catalog.name(entry.exerciseID)),
                        entry.supersetGroup.map(String.init) ?? "",
                        CSVText.escape(entry.notes),
                        String(i),
                        typeName(set.kind),
                        number(set.weight),
                        set.reps.map(String.init) ?? "",
                        number(set.distance.map { $0 / 1000 }),
                        set.seconds.map(String.init) ?? "",
                        number(set.rpe),
                    ])
                }
            }
        }
        return CSV.encode(rows)
    }

    static func typeName(_ kind: SetKind) -> String {
        switch kind {
        case .normal: "normal"
        case .warmup: "warmup"
        case .drop: "dropset"
        case .failure: "failure"
        }
    }

    private static func number(_ value: Double?) -> String {
        guard let value else { return "" }
        return String(format: "%.3f", value).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
    }

    /// Writes the CSV to a temporary file named for today, for the share sheet.
    @MainActor
    static func file(_ workouts: [Workout], catalog: ExerciseCatalog) throws -> URL {
        let day = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let name = "Spotter workouts \(day).csv"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try csv(workouts, catalog: catalog).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

// MARK: - Import

struct ImportedSet: Equatable {
    var kind: SetKind = .normal
    var weightKg: Double?
    var reps: Int?
    var distanceM: Double?
    var seconds: Int?
    var rpe: Double?

    var isEmpty: Bool { weightKg == nil && reps == nil && distanceM == nil && seconds == nil }
}

struct ImportedExercise: Equatable {
    var name: String
    var notes: String = ""
    var superset: Int?
    var sets: [ImportedSet] = []
}

struct ImportedWorkout: Equatable {
    var name: String
    var start: Date
    var end: Date
    var notes: String = ""
    var exercises: [ImportedExercise] = []
}

enum ImportSource: String {
    case strong = "Strong"
    case hevy = "Hevy or Spotter"
}

struct ImportResult {
    var source: ImportSource
    var workouts: [ImportedWorkout]
    /// Rows without any weight, reps, time or distance (rest timers, blank sets).
    var skippedRows: Int

    /// Distinct exercise names, in first-seen order.
    var exerciseNames: [String] {
        var seen = Set<String>()
        return workouts.flatMap(\.exercises).map(\.name).filter { seen.insert($0).inserted }
    }
}

enum ImportError: LocalizedError {
    case unrecognised
    case empty

    var errorDescription: String? {
        switch self {
        case .unrecognised: "This doesn't look like a Strong or Hevy export. Export a CSV from the app's settings and try again."
        case .empty: "There are no workouts in this file."
        }
    }
}

/// Reads Strong and Hevy CSV exports (and Lift's own export). Columns are found by name,
/// so extra or reordered columns are fine.
enum WorkoutImporter {
    /// `unit` is the unit Strong exported weights and distances in (Strong doesn't say).
    static func parse(_ text: String, unit: WeightUnit) throws -> ImportResult {
        let text = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let delimiter = CSV.delimiter(for: text)
        let rows = CSV.parse(text, delimiter: delimiter)
        guard let header = rows.first else { throw ImportError.empty }
        let columns = Dictionary(header.enumerated().map { ($1.trimmingCharacters(in: .whitespaces).lowercased(), $0) },
                                 uniquingKeysWith: { a, _ in a })
        let body = Array(rows.dropFirst())
        let commaDecimals = delimiter == ";"

        let result: ImportResult
        if columns["exercise_title"] != nil, columns["start_time"] != nil {
            result = parseHevy(body, columns)
        } else if columns["exercise name"] != nil, columns["date"] != nil {
            result = parseStrong(body, columns, unit: unit, commaDecimals: commaDecimals)
        } else {
            throw ImportError.unrecognised
        }
        guard !result.workouts.isEmpty else { throw ImportError.empty }
        return result
    }

    // MARK: Hevy (and Lift)

    private static func parseHevy(_ rows: [[String]], _ c: [String: Int]) -> ImportResult {
        let weightLb = c["weight_kg"] == nil && c["weight_lbs"] != nil
        let distanceMiles = c["distance_km"] == nil && c["distance_miles"] != nil
        var workouts: [ImportedWorkout] = []
        var keys: [String] = []
        var skipped = 0
        let dayFirst = dayFirst(column: "start_time", rows, c)

        for row in rows {
            func v(_ name: String) -> String { c[name].flatMap { $0 < row.count ? row[$0] : nil }?.trimmingCharacters(in: .whitespaces) ?? "" }
            func t(_ name: String) -> String { c[name].flatMap { $0 < row.count ? row[$0] : nil }.map(CSVText.importText) ?? "" }
            guard let start = parseDate(v("start_time"), dayFirst: dayFirst) else { skipped += 1; continue }
            let key = v("title") + "|" + v("start_time")
            var set = ImportedSet()
            set.kind = kind(v("set_type"))
            set.weightKg = number(weightLb ? v("weight_lbs") : v("weight_kg")).map { weightLb ? WeightUnit.lb.toKg($0) : $0 }
            set.reps = number(v("reps")).map { Int($0.rounded()) }
            set.distanceM = number(distanceMiles ? v("distance_miles") : v("distance_km")).map { $0 * (distanceMiles ? 1609.344 : 1000) }
            set.seconds = number(v("duration_seconds")).map { Int($0.rounded()) }
            set.rpe = number(v("rpe"))
            if set.weightKg == 0 && set.reps == nil { set.weightKg = nil }
            if set.distanceM == 0 { set.distanceM = nil }
            if set.seconds == 0 { set.seconds = nil }
            if set.isEmpty { skipped += 1; continue }

            if keys.last != key {
                let end = parseDate(v("end_time"), dayFirst: dayFirst) ?? start.addingTimeInterval(3600)
                let title = t("title")
                workouts.append(ImportedWorkout(name: title.isEmpty ? "Workout" : title, start: start,
                                                end: max(end, start.addingTimeInterval(60)), notes: t("description")))
                keys.append(key)
            }
            append(set, exercise: t("exercise_title"), notes: t("exercise_notes"), superset: Int(v("superset_id")), to: &workouts[workouts.count - 1])
        }
        return ImportResult(source: .hevy, workouts: workouts, skippedRows: skipped)
    }

    // MARK: Strong

    private static func parseStrong(_ rows: [[String]], _ c: [String: Int], unit: WeightUnit, commaDecimals: Bool) -> ImportResult {
        var workouts: [ImportedWorkout] = []
        var keys: [String] = []
        var skipped = 0
        let dayFirst = dayFirst(column: "date", rows, c)

        for row in rows {
            func v(_ name: String) -> String { c[name].flatMap { $0 < row.count ? row[$0] : nil }?.trimmingCharacters(in: .whitespaces) ?? "" }
            func t(_ name: String) -> String { c[name].flatMap { $0 < row.count ? row[$0] : nil }.map(CSVText.importText) ?? "" }
            func n(_ name: String) -> Double? { number(commaDecimals ? v(name).replacingOccurrences(of: ",", with: ".") : v(name)) }
            guard let start = parseDate(v("date"), dayFirst: dayFirst) else { skipped += 1; continue }
            let key = v("date") + "|" + v("workout name")

            // A per-row unit column, when present, wins over the one chosen in the app.
            let rowUnit: WeightUnit = v("weight unit").lowercased().hasPrefix("lb") ? .lb : (v("weight unit").lowercased().hasPrefix("kg") ? .kg : unit)
            var set = ImportedSet()
            set.kind = kind(v("set order"))
            set.weightKg = n("weight").map(rowUnit.toKg)
            set.reps = n("reps").map { Int($0.rounded()) }
            set.distanceM = n("distance").map(rowUnit.toMetres)
            set.seconds = n("seconds").map { Int($0.rounded()) }
            set.rpe = n("rpe")
            if set.weightKg == 0 && (set.reps ?? 0) == 0 { set.weightKg = nil }
            if set.reps == 0 { set.reps = nil }
            if set.distanceM == 0 { set.distanceM = nil }
            if set.seconds == 0 { set.seconds = nil }
            if set.isEmpty { skipped += 1; continue }

            if keys.last != key {
                let length = duration(v("duration")) ?? 3600
                let title = t("workout name")
                workouts.append(ImportedWorkout(name: title.isEmpty ? "Workout" : title, start: start,
                                                end: start.addingTimeInterval(max(length, 60)), notes: t("workout notes")))
                keys.append(key)
            }
            append(set, exercise: t("exercise name"), notes: t("notes"), superset: nil, to: &workouts[workouts.count - 1])
        }
        return ImportResult(source: .strong, workouts: workouts, skippedRows: skipped)
    }

    // MARK: Helpers

    /// Consecutive rows of the same exercise form one exercise; a repeat later in the workout starts a new one.
    private static func append(_ set: ImportedSet, exercise name: String, notes: String, superset: Int?, to workout: inout ImportedWorkout) {
        if workout.exercises.last?.name == name {
            workout.exercises[workout.exercises.count - 1].sets.append(set)
        } else {
            workout.exercises.append(ImportedExercise(name: name.isEmpty ? "Unknown exercise" : name, notes: notes, superset: superset, sets: [set]))
        }
    }

    static func kind(_ text: String) -> SetKind {
        switch text.lowercased() {
        case "warmup", "warm up", "warm-up", "w": .warmup
        case "dropset", "drop set", "drop", "d": .drop
        case "failure", "f": .failure
        default: .normal
        }
    }

    static func number(_ text: String) -> Double? {
        guard !text.isEmpty, let value = Double(text), value.isFinite else { return nil }
        return value
    }

    /// "1h 5m", "45m", "30s", "1h"; a bare number is minutes if small, otherwise seconds.
    static func duration(_ text: String) -> TimeInterval? {
        let lower = text.lowercased()
        if let plain = Double(lower) { return plain <= 600 ? plain * 60 : plain }
        var total: TimeInterval = 0
        var found = false
        for (unit, factor) in [("h", 3600.0), ("m", 60.0), ("s", 1.0)] {
            if let range = lower.range(of: #"(\d+)\s*"# + unit + #"(?![a-z])"#, options: .regularExpression) {
                let digits = lower[range].filter(\.isNumber)
                total += (Double(digits) ?? 0) * factor
                found = true
            }
        }
        return found ? total : nil
    }

    private nonisolated static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }

    private static let formatters: [DateFormatter] = [
        "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "d MMM yyyy, HH:mm", "dd MMM yyyy, HH:mm",
        "d MMM yyyy HH:mm", "MMM d, yyyy, h:mm a",
    ].map { formatter($0) }

    /// Slash dates go only to these, never to the formatters above (which would misread "03/04/26" as year 3).
    private static let slashFormatters: [String: DateFormatter] = Dictionary(uniqueKeysWithValues: [
        "MM/dd/yyyy HH:mm", "dd/MM/yyyy HH:mm", "MM/dd/yy HH:mm", "dd/MM/yy HH:mm",
    ].map { ($0, formatter($0)) })

    /// Day/month/year with a 2- or 4-digit year; any other text containing "/" is not a date.
    private static let slashDate = try! NSRegularExpression(pattern: #"^\s*\d{1,2}/\d{1,2}/(\d{4}|\d{2})(?!\d)"#)
    /// Whether slash dates ("03/04/2026") in a file are day-first. Decided once per file from every date in it: a first number
    /// above 12 means day-first, a second number above 12 means month-first, and an ambiguous file follows `locale`.
    static func dayFirst(_ samples: [String], locale: Locale = .current) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: #"^\s*(\d{1,2})/(\d{1,2})/\d{2,4}"#) else { return false }
        var firstOver12 = false, secondOver12 = false
        for sample in samples {
            let range = NSRange(sample.startIndex..., in: sample)
            guard let match = regex.firstMatch(in: sample, range: range),
                  let a = Range(match.range(at: 1), in: sample).flatMap({ Int(sample[$0]) }),
                  let b = Range(match.range(at: 2), in: sample).flatMap({ Int(sample[$0]) }) else { continue }
            if a > 12 { firstOver12 = true }
            if b > 12 { secondOver12 = true }
        }
        if firstOver12 { return true }
        if secondOver12 { return false }
        let pattern = DateFormatter.dateFormat(fromTemplate: "dMy", options: 0, locale: locale) ?? ""
        guard let d = pattern.firstIndex(of: "d"), let m = pattern.firstIndex(of: "M") else { return false }
        return d < m
    }

    private static func dayFirst(column: String, _ rows: [[String]], _ c: [String: Int]) -> Bool {
        guard let index = c[column] else { return false }
        return dayFirst(rows.compactMap { $0.indices.contains(index) ? $0[index].trimmingCharacters(in: .whitespaces) : nil })
    }

    static func parseDate(_ text: String, dayFirst: Bool = false) -> Date? {
        guard !text.isEmpty else { return nil }
        if text.contains("/") {
            guard let match = slashDate.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
            let years = match.range(at: 1).length
            let format = (dayFirst ? "dd/MM/" : "MM/dd/") + (years == 4 ? "yyyy" : "yy") + " HH:mm"
            return slashFormatters[format]?.date(from: text.trimmingCharacters(in: .whitespaces))
        }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: text) { return date }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: text) { return date }
        for f in formatters { if let date = f.date(from: text) { return date } }
        return nil
    }
}

// MARK: - Matching exercise names

/// Maps names like "Bench Press (Barbell)" or "Bicep Curl (Dumbbell)" onto the built-in library.
enum ExerciseMatcher {
    struct Key: Hashable {
        var tokens: String
        var equipment: String?
    }

    /// Words that name equipment, wherever they appear (in parentheses or not).
    private static let equipmentWords: [(String, String)] = [
        ("smith machine", "machine"), ("ez bar", "barbell"), ("trap bar", "barbell"), ("resistance band", "band"),
        ("body weight", "bodyweight"), ("bodyweight", "bodyweight"), ("barbell", "barbell"), ("dumbbell", "dumbbell"),
        ("kettlebell", "kettlebell"), ("cable", "cable"), ("machine", "machine"), ("lever", "machine"),
        ("band", "band"), ("weighted", "plate"), ("assisted", "machine"), ("plate", "plate"),
    ]

    private static let ignored: Set<String> = ["the", "a", "with", "on", "straight", "bar", "rope", "grip", "standing"]

    static func key(_ name: String) -> Key {
        var text = " " + name.lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "(", with: " ")
            .replacingOccurrences(of: ")", with: " ")
            .replacingOccurrences(of: "/", with: " ")
            .replacingOccurrences(of: "pullup", with: "pull up")
            .replacingOccurrences(of: "chinup", with: "chin up")
            .replacingOccurrences(of: "pushup", with: "push up")
            .replacingOccurrences(of: "situp", with: "sit up")
            .replacingOccurrences(of: "pull down", with: "pulldown")
            .replacingOccurrences(of: "push down", with: "pushdown")
            .replacingOccurrences(of: "skullcrusher", with: "skull crusher") + " "
        var equipment: String?
        for (word, kind) in equipmentWords where text.contains(" \(word) ") {
            equipment = equipment ?? kind
            text = text.replacingOccurrences(of: " \(word) ", with: " ")
        }
        var tokens = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            .filter { !ignored.contains($0) }
            .map(singular)
        if tokens.contains("curl") { tokens.removeAll { $0 == "bicep" } }
        // "Standing calf raise" and "calf raise" are the same thing; "standing" is already ignored.
        return Key(tokens: tokens.sorted().joined(separator: " "), equipment: equipment)
    }

    private static func singular(_ word: String) -> String {
        switch word {
        case "flyes", "flys", "flies", "flye": return "fly"
        case "triceps": return "tricep"
        case "biceps": return "bicep"
        default:
            if word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss") { return String(word.dropLast()) }
            return word
        }
    }

    /// Common names in other apps that don't match ours word for word. Keys are `key(name)` forms.
    private static let aliases: [Key: String] = {
        let pairs: [(String, String)] = [
            ("Squat (Barbell)", "back-squat"), ("Back Squat", "back-squat"), ("Air Squat", "bodyweight-squat"),
            ("Squat (Bodyweight)", "bodyweight-squat"), ("Bent Over Row (Barbell)", "barbell-row"),
            ("Bent Over One Arm Row (Dumbbell)", "dumbbell-row"), ("Row (Dumbbell)", "dumbbell-row"),
            ("Dumbbell Row", "dumbbell-row"), ("Military Press", "overhead-press"), ("Shoulder Press (Barbell)", "overhead-press"),
            ("Overhead Press (Dumbbell)", "seated-dumbbell-shoulder-press"), ("Shoulder Press (Dumbbell)", "seated-dumbbell-shoulder-press"),
            ("Lat Pulldown (Machine)", "lat-pulldown"), ("Leg Curl (Machine)", "seated-leg-curl"), ("Leg Curl", "seated-leg-curl"),
            ("Incline Bench Press (Dumbbell)", "incline-dumbbell-press"), ("Chest Fly (Dumbbell)", "dumbbell-fly"),
            ("Chest Fly (Cable)", "cable-crossover"), ("Cable Fly", "cable-crossover"), ("Chest Fly (Machine)", "pec-deck"),
            ("Butterfly", "pec-deck"), ("Chest Dip", "dips"), ("Triceps Dip", "dips"), ("Lying Triceps Extension (Barbell)", "skull-crusher"),
            ("Triceps Extension (Dumbbell)", "overhead-triceps-extension"), ("Incline Curl (Dumbbell)", "incline-dumbbell-curl"),
            ("Goblet Squat (Dumbbell)", "goblet-squat"), ("Lunge (Dumbbell)", "reverse-lunge"), ("Lunge", "reverse-lunge"),
            ("Calf Raise (Dumbbell)", "standing-calf-raise"), ("Calf Raise", "standing-calf-raise"),
            ("Rear Delt Fly (Dumbbell)", "reverse-fly"), ("Reverse Fly (Dumbbell)", "reverse-fly"), ("Ab Wheel", "ab-wheel-rollout"),
            ("Hyperextension", "back-extension"), ("Leg Raise", "lying-leg-raise"), ("Hip Thrust (Barbell)", "barbell-hip-thrust"),
            ("Shrug (Barbell)", "barbell-shrug"), ("Seated Row (Machine)", "seated-cable-row"),
            ("Triceps Pushdown", "triceps-pushdown"), ("Sit Up", "crunch"),
        ]
        return Dictionary(pairs.map { (key($0.0), $0.1) }, uniquingKeysWith: { a, _ in a })
    }()

    /// The id of the built-in or custom exercise this name means, or nil if unsure.
    static func match(_ name: String, in exercises: [ExerciseInfo]) -> String? {
        if let exact = exercises.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return exact.id }
        let wanted = key(name)
        if let id = aliases[wanted], exercises.contains(where: { $0.id == id }) { return id }
        // Equipment missing in the name ("Leg Press"): the alias without it.
        if wanted.equipment != nil, let id = aliases[Key(tokens: wanted.tokens, equipment: nil)],
           let info = exercises.first(where: { $0.id == id }), info.equipment == wanted.equipment {
            return id
        }
        let candidates = exercises.filter { !$0.isCustom && key($0.name).tokens == wanted.tokens }
        if let equipment = wanted.equipment {
            let same = candidates.filter { (key($0.name).equipment ?? $0.equipment) == equipment || $0.equipment == equipment }
            return same.count == 1 ? same[0].id : nil
        }
        if candidates.count == 1 { return candidates[0].id }
        // No equipment given and several versions ("Pull-Up", "Weighted Pull-Up"): the plain one.
        let plain = candidates.filter { key($0.name).equipment == nil }
        return plain.count == 1 ? plain[0].id : nil
    }

    /// Equipment slug to give a new custom exercise made from this name.
    static func equipment(for name: String) -> String {
        key(name).equipment ?? "other"
    }
}

// MARK: - Saving an import

enum ImportCommit {
    /// What happens to each imported exercise name: a library id, or nil to create a custom exercise.
    typealias Mapping = [String: String?]

    struct Outcome {
        var workouts = 0
        var duplicates = 0
        var sets = 0
        var newExercises = 0
    }

    /// Workouts within a minute of one already in Lift are treated as the same workout and skipped.
    @MainActor
    static func duplicates(in result: ImportResult, context: ModelContext) -> Set<Int> {
        let existing = ((try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil }))) ?? []).map(\.startedAt)
        return Set(result.workouts.indices.filter { i in
            existing.contains { abs($0.timeIntervalSince(result.workouts[i].start)) < 60 }
        })
    }

    @MainActor
    static func save(_ result: ImportResult, mapping: Mapping, context: ModelContext, catalog: ExerciseCatalog) -> Outcome {
        var outcome = Outcome()
        let skip = duplicates(in: result, context: context)
        var ids: [String: String] = [:]

        for name in result.exerciseNames {
            if let mapped = mapping[name] ?? nil {
                ids[name] = mapped
                continue
            }
            let sets = result.workouts.flatMap(\.exercises).filter { $0.name == name }.flatMap(\.sets)
            let custom = CustomExercise(name: name, equipment: ExerciseMatcher.equipment(for: name), muscle: "full_body",
                                        tracking: tracking(for: sets), animationID: nil)
            custom.notes = "Imported from \(result.source.rawValue)."
            context.insert(custom)
            ids[name] = custom.id
            outcome.newExercises += 1
        }

        let rest = UserDefaults.standard.object(forKey: "defaultRest") as? Int ?? 90
        for (i, imported) in result.workouts.enumerated() {
            guard !skip.contains(i) else { outcome.duplicates += 1; continue }
            let workout = Workout(name: imported.name, startedAt: imported.start)
            workout.endedAt = imported.end
            workout.notes = imported.notes
            for (order, exercise) in imported.exercises.enumerated() {
                guard let id = ids[exercise.name] else { continue }
                let entry = WorkoutExercise(exerciseID: id, order: order, restSeconds: rest, supersetGroup: exercise.superset)
                entry.notes = exercise.notes
                entry.sets = exercise.sets.enumerated().map { j, s in
                    let set = WorkoutSet(order: j, kind: s.kind, weight: s.weightKg, reps: s.reps, seconds: s.seconds,
                                         distance: s.distanceM, rpe: s.rpe)
                    set.completed = true
                    return set
                }
                outcome.sets += entry.sets.count
                workout.exercises.append(entry)
            }
            context.insert(workout)
            outcome.workouts += 1
        }
        context.saveOrLog()
        catalog.reloadCustom(from: context)
        return outcome
    }

    static func tracking(for sets: [ImportedSet]) -> Tracking {
        if sets.contains(where: { $0.distanceM != nil }) { return .distanceDuration }
        if sets.contains(where: { ($0.weightKg ?? 0) > 0 }) { return .weightReps }
        if sets.contains(where: { $0.reps != nil }) { return .reps }
        if sets.contains(where: { $0.seconds != nil }) { return .duration }
        return .weightReps
    }
}
