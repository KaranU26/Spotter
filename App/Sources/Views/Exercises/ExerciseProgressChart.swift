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
    case leastAssistance = "Least assistance"

    var id: String { rawValue }

    static func available(for tracking: Tracking) -> [ProgressMetric] {
        switch tracking {
        case .weightReps, .weightedReps: [.oneRepMax, .heaviest, .bestSet, .sessionVolume, .totalReps]
        case .assistedReps: [.mostReps, .totalReps, .leastAssistance]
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
        case .leastAssistance:
            // Weight is the assistance here; a logged 0 kg (unassisted) is the best value.
            return sets.filter { ($0.reps ?? 0) > 0 }.compactMap(\.weight).min().map(unit.fromKg)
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
        case .oneRepMax, .heaviest, .leastAssistance: "\(value.formatted(.number.precision(.fractionLength(0...1)))) \(unit.rawValue)"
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
    @Environment(\.overlay) private var overlay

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
                Button {
                    overlay.choose("Chart", options: options.map { Choice($0, $0.rawValue) }, selected: metric) { picked in
                        withAnimation(Motion.snappy) { self.metric = picked }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(metric.rawValue).font(.display(17, .bold)).foregroundStyle(Theme.chalk)
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.ash)
                    }
                }
                .buttonStyle(.pressable)
                Spacer()
                if let shown = selected ?? points.last {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(metric.format(shown.value, unit: unit))
                            .font(.number(18, .bold))
                            .foregroundStyle(selected == nil ? Theme.chalk : Theme.signal)
                            .contentTransition(.numericText())
                        Text(shown.date.formatted(date: .abbreviated, time: .omitted))
                            .font(.system(size: TypeScale.size(12))).foregroundStyle(Theme.ash)
                    }
                    .animation(Motion.snappy, value: shown.date)
                }
            }

            if points.count >= 2 {
                let low = (points.map(\.value).min() ?? 0)
                let high = (points.map(\.value).max() ?? 1)
                let floor = low - (high - low) * 0.15
                Chart(points) { p in
                    AreaMark(x: .value("Date", p.date), yStart: .value("Floor", floor), yEnd: .value(metric.rawValue, p.value))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(LinearGradient(colors: [Theme.signal.opacity(0.28), Theme.signal.opacity(0)],
                                                        startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Date", p.date), y: .value(metric.rawValue, p.value))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .foregroundStyle(Theme.signal)
                    PointMark(x: .value("Date", p.date), y: .value(metric.rawValue, p.value))
                        .symbolSize(p.date == selected?.date ? 110 : 22)
                        .foregroundStyle(p.date == selected?.date ? Theme.chalk : Theme.signal)
                    if let selected {
                        RuleMark(x: .value("Selected", selected.date))
                            .foregroundStyle(Theme.chalk.opacity(0.25))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                }
                .chartYScale(domain: floor...(high + (high - low) * 0.08 + 0.0001))
                .chartXSelection(value: $selectedDate)
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                        AxisGridLine().foregroundStyle(Theme.rule)
                        AxisValueLabel().foregroundStyle(Theme.ash)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day()).foregroundStyle(Theme.ash)
                    }
                }
                .frame(height: 190)

                if let first = points.first, let last = points.last, first.value > 0 {
                    let change = (last.value - first.value) / first.value
                    Text("\(change >= 0 ? "+" : "")\(Int((change * 100).rounded()))% over \(points.count) sessions")
                        .font(.caption)
                        .foregroundStyle((metric == .leastAssistance ? change <= 0 : change >= 0) ? Theme.positiveText : Theme.ash)
                }
            } else {
                Text("Not enough sessions in this range.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            }

            SegmentedTabs(options: ChartRange.allCases.map { ($0, $0.rawValue) }, selection: $range, compact: true)
        }
    }
}
