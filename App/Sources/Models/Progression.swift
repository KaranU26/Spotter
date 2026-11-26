import Foundation

/// A logged set reduced to what progression rules need.
struct SetSample: Equatable {
    var weight: Double
    var reps: Int
    var rpe: Double?
    var isFailure = false
}

/// What to do next time, with a one-line reason the user can check.
struct Suggestion: Equatable {
    enum Kind: Equatable { case increase, repeatWeight, addRep }

    var kind: Kind
    /// kg; nil for bodyweight exercises.
    var weight: Double?
    var reps: Int
    var reason: String
}

/// Simple, explainable progression: no AI, just the classic "hit all your reps, add weight" rule.
enum Progression {
    /// Weight step in kg for the user's unit and the exercise's equipment.
    static func increment(equipment: String, unit: WeightUnit) -> Double {
        switch unit {
        case .kg:
            switch equipment {
            case "dumbbell": 2
            case "kettlebell": 4
            default: 2.5
            }
        case .lb:
            unit.toKg(equipment == "kettlebell" ? 10 : 5)
        }
    }

    /// Suggests the next session's working sets from the last session's working sets (warm-ups excluded).
    static func suggest(last: [SetSample], tracking: Tracking, equipment: String, unit: WeightUnit) -> Suggestion? {
        let sets = last.filter { $0.reps > 0 }
        guard !sets.isEmpty else { return nil }

        if tracking == .reps || tracking == .assistedReps || (tracking == .weightedReps && sets.allSatisfy { $0.weight == 0 }) {
            let best = sets.map(\.reps).max() ?? 0
            let worst = sets.map(\.reps).min() ?? 0
            if worst >= best - 1 {
                return Suggestion(kind: .addRep, weight: nil, reps: best + 1,
                                  reason: "Every set reached \(worst)+ reps last time. Aim for \(best + 1).")
            }
            return Suggestion(kind: .repeatWeight, weight: nil, reps: best,
                              reason: "Reps fell from \(best) to \(worst) last time. Aim for \(best) on every set.")
        }
        guard tracking == .weightReps || tracking == .weightedReps else { return nil }

        let top = sets.map(\.weight).max() ?? 0
        guard top > 0 else { return nil }
        let topSets = sets.filter { abs($0.weight - top) < 0.01 }
        let target = topSets.first?.reps ?? 0
        let worst = topSets.map(\.reps).min() ?? 0
        let rpes = topSets.compactMap(\.rpe)
        let rpe = rpes.isEmpty ? nil : rpes.reduce(0, +) / Double(rpes.count)
        let topText = "\(unit.format(top)) × \(target)"

        if topSets.contains(where: \.isFailure) || (rpe ?? 0) >= 9.5 {
            return Suggestion(kind: .repeatWeight, weight: top, reps: target,
                              reason: "Last time was close to max effort. Repeat \(topText) and own it.")
        }
        if worst >= target - 1 && (rpe ?? 0) <= 8.5 {
            let next = top + increment(equipment: equipment, unit: unit)
            // Average RPE to the nearest half, as it's logged.
            let rpeText = rpe.map { " at about RPE \(WeightUnit.format(($0 * 2).rounded() / 2))" } ?? ""
            let hit = worst >= target ? "every set" : "every set within a rep"
            return Suggestion(kind: .increase, weight: next, reps: target,
                              reason: "You hit \(topText) on \(hit)\(rpeText). Add \(unit.format(next - top)).")
        }
        return Suggestion(kind: .repeatWeight, weight: top, reps: target,
                          reason: "Reps dropped from \(target) to \(worst). Stay at \(unit.format(top)) until every set hits \(target).")
    }
}

/// Weekly load and recovery per muscle, from completed working sets.
/// A set counts 1 for its primary muscle and ½ for each secondary one.
enum MuscleLoad {
    struct Entry {
        var date: Date
        var muscle: String
        var secondary: [String]
    }

    /// Sets per muscle in the window ending at `now`.
    static func sets(_ entries: [Entry], since start: Date, now: Date = .now) -> [String: Double] {
        var result: [String: Double] = [:]
        for e in entries where e.date >= start && e.date <= now {
            result[e.muscle, default: 0] += 1
            for m in e.secondary { result[m, default: 0] += 0.5 }
        }
        return result
    }

    /// How long fatigue takes to fade: each set's effect halves every ~25 hours.
    static let decayHours: Double = 36
    /// Fatigue at which a muscle shows as 0 % recovered (roughly a hard session of 8 sets just finished).
    static let capacity: Double = 8

    /// 0…1 per muscle; muscles not listed are fully recovered.
    static func recovery(_ entries: [Entry], now: Date = .now) -> [String: Double] {
        var fatigue: [String: Double] = [:]
        for e in entries {
            let hours = now.timeIntervalSince(e.date) / 3600
            guard hours >= 0, hours < 24 * 7 else { continue }
            let w = exp(-hours / decayHours)
            fatigue[e.muscle, default: 0] += w
            for m in e.secondary { fatigue[m, default: 0] += 0.5 * w }
        }
        return fatigue.mapValues { max(0, min(1, 1 - $0 / capacity)) }
    }
}
