import SwiftUI

/// Bars, plates and rounding for the plate and warm-up calculators. Works in display units.
enum PlateMath {
    static let barKey = "barWeight"
    /// Stored in kg.
    static let defaultBar = 20.0

    struct Bar {
        let kg: Double
        let label: String
    }

    static func bars(for unit: WeightUnit) -> [Bar] {
        switch unit {
        case .kg:
            [Bar(kg: 20, label: "Olympic 20 kg"), Bar(kg: 15, label: "Women's 15 kg"),
             Bar(kg: 10, label: "EZ / technique 10 kg"), Bar(kg: 0, label: "No bar")]
        case .lb:
            [Bar(kg: unit.toKg(45), label: "Olympic 45 lb"), Bar(kg: unit.toKg(35), label: "Women's 35 lb"),
             Bar(kg: unit.toKg(25), label: "EZ 25 lb"), Bar(kg: 0, label: "No bar")]
        }
    }

    /// The saved bar if it belongs to this unit system, else the standard one.
    static func bar(for unit: WeightUnit) -> Double {
        let saved = UserDefaults.standard.object(forKey: barKey) as? Double ?? defaultBar
        let options = bars(for: unit)
        return options.first { abs($0.kg - saved) < 0.01 }?.kg ?? options[0].kg
    }

    /// Plates available per side, heaviest first, in display units.
    static func plates(for unit: WeightUnit) -> [Double] {
        unit == .kg ? [25, 20, 15, 10, 5, 2.5, 1.25] : [45, 35, 25, 10, 5, 2.5]
    }

    /// Greedy per-side load for `target` on a `bar` (display units). Returns the plates and what couldn't be matched.
    static func perSide(target: Double, bar: Double, unit: WeightUnit) -> (plates: [Double], remainder: Double) {
        var left = max((target - bar) / 2, 0)
        var plates: [Double] = []
        for plate in Self.plates(for: unit) {
            while left + 0.0001 >= plate {
                plates.append(plate)
                left -= plate
            }
        }
        return (plates, left * 2)
    }

    /// Nearest weight you can actually load (display units).
    static func loadable(_ value: Double, bar: Double, unit: WeightUnit) -> Double {
        let step = (plates(for: unit).last ?? 1.25) * 2
        guard value > bar else { return bar }
        return bar + ((value - bar) / step).rounded() * step
    }

    /// Standard plate colours, so the diagram matches a real gym.
    static func color(_ plate: Double, unit: WeightUnit) -> Color {
        let kg = unit.toKg(plate)
        switch kg {
        case 24...: return Theme.Plate.red
        case 19...: return Theme.Plate.blue
        case 14...: return Theme.Plate.yellow
        case 9...: return Theme.Plate.green
        case 4.5...: return Color(white: 0.9)
        case 2...: return Color(white: 0.35)
        default: return Color(white: 0.6)
        }
    }
}

/// What to load on each side of the bar for a target weight.
struct PlateCalculatorView: View {
    let targetKg: Double

    @Environment(\.dismiss) private var dismiss
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @State private var target: Double?
    @State private var barKg = PlateMath.defaultBar
    @Environment(\.overlay) private var overlay

    var body: some View {
        let bar = unit.fromKg(barKg)
        let total = target ?? unit.fromKg(targetKg)
        let load = PlateMath.perSide(target: total, bar: bar, unit: unit)
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Target")
                        Spacer()
                        NumberField(value: $target, placeholder: EditableNumber.format(unit.fromKg(targetKg)), decimals: true)
                            .frame(width: 100)
                        Text(unit.rawValue).foregroundStyle(.secondary)
                    }
                    ValueRow(title: "Bar", value: PlateMath.bars(for: unit).first { abs($0.kg - barKg) < 0.01 }?.label ?? "") {
                        overlay.choose("Bar", options: PlateMath.bars(for: unit).map { Choice($0.kg, $0.label) }, selected: barKg) { barKg = $0 }
                    }
                    .listRowInsets(EdgeInsets())
                }
                Section {
                    BarDiagram(plates: load.plates, unit: unit)
                        .frame(height: 120)
                        .listRowInsets(EdgeInsets(top: 16, leading: 8, bottom: 16, trailing: 8))
                }
                Section("Each side") {
                    if load.plates.isEmpty {
                        Text(total <= bar ? "Just the bar." : "No plates fit.").foregroundStyle(.secondary)
                    }
                    ForEach(Self.grouped(load.plates), id: \.plate) { item in
                        HStack {
                            Circle().fill(PlateMath.color(item.plate, unit: unit)).frame(width: 14, height: 14)
                            Text("\(WeightUnit.format(item.plate)) \(unit.rawValue)")
                            Spacer()
                            Text("× \(item.count)").monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    if load.remainder > 0.01 {
                        Label("\(WeightUnit.format(load.remainder)) \(unit.rawValue) short of the target with standard plates. Loaded: \(WeightUnit.format(total - load.remainder)) \(unit.rawValue).",
                              systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .inkList()
            .navigationTitle("Plate Calculator")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { dismissKeyboard() }
                }
            }
            .onAppear { barKg = PlateMath.bar(for: unit) }
        }
        .presentationDetents([.medium, .large])
    }

    static func grouped(_ plates: [Double]) -> [(plate: Double, count: Int)] {
        var result: [(plate: Double, count: Int)] = []
        for plate in plates {
            if let last = result.last, last.plate == plate {
                result[result.count - 1].count += 1
            } else {
                result.append((plate, 1))
            }
        }
        return result
    }
}

/// Side view of a loaded bar: plates scale with their weight, mirrored on both sides.
struct BarDiagram: View {
    let plates: [Double]
    let unit: WeightUnit

    var body: some View {
        GeometryReader { geo in
            let heaviest = PlateMath.plates(for: unit).first ?? 1
            let midY = geo.size.height / 2
            ZStack {
                Capsule().fill(Color(white: 0.6)).frame(height: 8)
                Capsule().fill(Color(white: 0.75)).frame(width: geo.size.width * 0.18, height: 14)
                HStack(spacing: 0) {
                    side(reversed: true, heaviest: heaviest, height: geo.size.height)
                    Spacer(minLength: geo.size.width * 0.2)
                    side(reversed: false, heaviest: heaviest, height: geo.size.height)
                }
                .padding(.horizontal, 6)
            }
            .frame(height: geo.size.height)
            .position(x: geo.size.width / 2, y: midY)
        }
    }

    private func side(reversed: Bool, heaviest: Double, height: CGFloat) -> some View {
        let ordered = reversed ? plates.reversed() : plates
        return HStack(spacing: 2) {
            if !reversed { Spacer(minLength: 0) }
            ForEach(Array(ordered.enumerated()), id: \.offset) { _, plate in
                let fraction = 0.35 + 0.65 * sqrt(plate / heaviest)
                RoundedRectangle(cornerRadius: 3)
                    .fill(PlateMath.color(plate, unit: unit))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(.black.opacity(0.35), lineWidth: 1))
                    .frame(width: plate >= 10 ? 14 : 9, height: height * fraction)
            }
            if reversed { Spacer(minLength: 0) }
        }
    }
}

/// Adds a standard warm-up ramp in front of the working sets.
struct WarmupView: View {
    let entry: WorkoutExercise
    let editor: WorkoutEditor

    /// Heaviest working set from last time, used when this workout's sets are still empty.
    var previous: [WorkoutSet] = []

    @Environment(\.dismiss) private var dismiss
    @Environment(ExerciseCatalog.self) private var catalog
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @State private var working: Double?

    /// Fraction of the working weight and reps. 0 means "empty bar".
    static let ramp: [(fraction: Double, reps: Int)] = [(0, 10), (0.4, 5), (0.6, 3), (0.8, 2)]

    var body: some View {
        let usesBar = ["barbell", "plate"].contains(catalog[entry.exerciseID]?.equipment ?? "")
        let bar = usesBar ? unit.fromKg(PlateMath.bar(for: unit)) : 0
        let planned = entry.orderedSets.first { $0.kind != .warmup && ($0.weight ?? 0) > 0 }?.weight
        let lastTime = previous.filter { $0.kind != .warmup }.compactMap(\.weight).max()
        let suggested = (planned ?? lastTime).map(unit.fromKg)
        let target = working ?? suggested ?? 0
        let sets = Self.warmups(working: target, bar: bar, unit: unit, usesBar: usesBar)
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Working weight")
                        Spacer()
                        NumberField(value: $working, placeholder: suggested.map { EditableNumber.format($0) } ?? "0", decimals: true)
                            .frame(width: 100)
                        Text(unit.rawValue).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Ramp: empty bar × 10, then 40 % × 5, 60 % × 3 and 80 % × 2, rounded to plates you can load.")
                }
                Section("Warm-up sets") {
                    if sets.isEmpty {
                        Text("Enter a working weight heavier than the bar.").foregroundStyle(.secondary)
                    }
                    ForEach(Array(sets.enumerated()), id: \.offset) { _, set in
                        HStack {
                            Text("W").font(.subheadline.bold()).foregroundStyle(Theme.gold).frame(width: 24)
                            Text("\(WeightUnit.format(set.weight)) \(unit.rawValue)").monospacedDigit()
                            Spacer()
                            Text("× \(set.reps)").monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .inkList()
            .navigationTitle("Warm-up Sets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { dismissKeyboard() }
                }
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add \(sets.count)") {
                        withAnimation { editor.addWarmups(to: entry, sets.map { (unit.toKg($0.weight), $0.reps) }) }
                        dismiss()
                    }
                    .bold()
                    .disabled(sets.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    static func warmups(working: Double, bar: Double, unit: WeightUnit, usesBar: Bool) -> [(weight: Double, reps: Int)] {
        guard working > bar else { return [] }
        var result: [(weight: Double, reps: Int)] = []
        for step in ramp {
            if step.fraction == 0 && !usesBar { continue }
            let weight = step.fraction == 0 ? bar : PlateMath.loadable(working * step.fraction, bar: bar, unit: unit)
            guard weight < working - 0.01, weight > (result.last?.weight ?? -1) + 0.01 else { continue }
            result.append((weight, step.reps))
        }
        return result
    }
}
