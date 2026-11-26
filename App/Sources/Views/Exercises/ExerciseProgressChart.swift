import Charts
import SwiftUI

/// What to chart per session, depending on how the exercise is logged.
enum ProgressMetric: String, CaseIterable, Identifiable {
    case oneRepMax = "Est. 1RM"
    case heaviest = "Heaviest weight"
    case bestSet = "Best set volume"
    case sessionVolume = "Session volume"
    case totalReps = "Total reps"
    case mostReps = "Most reps"
    case longestHold = "Longest hold"
    case distance = "Distance"

    var id: String { rawValue }

    static func available(for tracking: Tracking) -> [ProgressMetric] {
        switch tracking {
        case .weightReps, .weightedReps: [.oneRepMax, .heaviest, .bestSet, .sessionVolume, .totalReps]
        case .assistedReps: [.mostReps, .totalReps, .heaviest]
        case .reps: [.mostReps, .totalReps]
        case .duration: [.longestHold]
        case .distanceDuration: [.distance]
        }
    }

    /// Value for one session, in display units.
    func value(_ session: ExerciseSession, unit: WeightUnit) -> Double? {
        let sets = session.sets.filter { $0.kind != .warmup }
        guard !sets.isEmpty else { return nil }
        switch self {
        case .oneRepMax: return sets.compactMap(\.estimatedOneRepMax).max().map(unit.fromKg)
        case .heaviest: return sets.compactMap(\.weight).filter { $0 > 0 }.max().map(unit.fromKg)
        case .bestSet: return sets.map(\.volume).filter { $0 > 0 }.max().map(unit.fromKg)
        case .sessionVolume: return unit.fromKg(sets.reduce(0) { $0 + $1.volume })
        case .totalReps: return Double(sets.compactMap(\.reps).reduce(0, +))
        case .mostReps: return sets.compactMap(\.reps).max().map(Double.init)
        case .longestHold: return sets.compactMap(\.seconds).max().map(Double.init)
        case .distance: return sets.compactMap(\.distance).max().map(unit.fromMetres)
        }
    }

    func format(_ value: Double, unit: WeightUnit) -> String {
        switch self {
        case .oneRepMax, .heaviest: "\(value.formatted(.number.precision(.fractionLength(0...1)))) \(unit.rawValue)"
        case .bestSet, .sessionVolume: "\(value.formatted(.number.precision(.fractionLength(0)))) \(unit.rawValue)"
        case .totalReps, .mostReps: "\(Int(value)) reps"
        case .longestHold: Durations.clock(Int(value))
        case .distance: "\(WeightUnit.format(value)) \(unit.distanceUnit)"
        }
    }
}

struct ExerciseProgressChart: View {
    /// Newest first.
    let sessions: [ExerciseSession]
    let tracking: Tracking

    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @State private var metric: ProgressMetric?
    @State private var range: ChartRange = .quarter
    @State private var selectedDate: Date?

    private struct Point: Identifiable {
        let date: Date
        let value: Double
        var id: Date { date }
    }

    var body: some View {
        let options = ProgressMetric.available(for: tracking)
        let metric = self.metric.flatMap { options.contains($0) ? $0 : nil } ?? options[0]
        let start = range.start()
        let points = sessions.reversed()
            .filter { start == nil || $0.date >= start! }
            .compactMap { s in metric.value(s, unit: unit).map { Point(date: s.date, value: $0) } }
        let selected = selectedDate.flatMap { date in points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) } }

        Card {
            HStack {
                Menu {
                    Picker("Metric", selection: Binding(get: { metric }, set: { self.metric = $0 })) {
                        ForEach(options) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(metric.rawValue).font(.headline)
                        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                    }
                }
                .tint(.primary)
                Spacer()
                if let shown = selected ?? points.last {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(metric.format(shown.value, unit: unit)).font(.subheadline.weight(.semibold).monospacedDigit())
                        Text(shown.date.formatted(date: .abbreviated, time: .omitted)).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }

            if points.count >= 2 {
                Chart(points) { p in
                    LineMark(x: .value("Date", p.date), y: .value(metric.rawValue, p.value))
                        .interpolationMethod(.monotone)
                    PointMark(x: .value("Date", p.date), y: .value(metric.rawValue, p.value))
                        .symbolSize(p.date == selected?.date ? 80 : 24)
                    if let selected {
                        RuleMark(x: .value("Selected", selected.date))
                            .foregroundStyle(.white.opacity(0.25))
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXSelection(value: $selectedDate)
                .foregroundStyle(Theme.accent)
                .frame(height: 180)

                if let first = points.first, let last = points.last, first.value > 0 {
                    let change = (last.value - first.value) / first.value
                    Text("\(change >= 0 ? "+" : "")\(Int((change * 100).rounded()))% over \(points.count) sessions")
                        .font(.caption)
                        .foregroundStyle(change >= 0 ? .green : .orange)
                }
            } else {
                Text("Not enough sessions in this range.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            }

            Picker("Range", selection: $range) {
                ForEach(ChartRange.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }
}
