import SwiftUI
import UIKit

// The logger's own number pad. Fields register in reading order so Next walks weight → reps →
// the next set, and "Complete set" ticks the set you're on. Outside the logger, NumberField falls
// back to the system keyboard.

@MainActor
@Observable
final class KeypadController {
    /// What the keypad needs to know about a field.
    struct Field {
        let id: AnyHashable
        /// Sort key: exercise order, set order, column.
        let order: [Int]
        /// Row to scroll into view.
        let scrollID: AnyHashable
        /// "Set 2", for the keypad's header.
        let title: String
        /// "kg", "reps", "sec".
        let unit: String
        let decimals: Bool
        /// ± key size, in the field's own units.
        let step: Double
        let value: Binding<Double?>
        /// Previous session's value; the ± keys start from it when the field is empty.
        let placeholder: Double?
        let complete: (() -> Void)?
        let isCompleted: () -> Bool
    }

    private(set) var active: Field?
    private(set) var text = ""
    /// The next digit replaces the number rather than adding to it.
    private(set) var fresh = true
    private var registry: [AnyHashable: Field] = [:]

    var activeID: AnyHashable? { active?.id }

    func register(_ field: Field) {
        registry[field.id] = field
        if active?.id == field.id { active = field }
    }

    func unregister(_ id: AnyHashable) {
        registry[id] = nil
    }

    func focus(_ field: Field) {
        Haptics.select()
        register(field)
        withAnimation(Motion.snappy) {
            active = field
            text = field.value.wrappedValue.map(Self.format) ?? ""
            fresh = true
        }
    }

    func close() {
        withAnimation(Motion.snappy) { active = nil }
    }

    func key(_ digit: String) {
        guard let field = active else { return }
        Haptics.tap()
        var next = fresh ? "" : text
        if digit == "." {
            guard field.decimals, !next.contains(".") else { return }
            if next.isEmpty { next = "0" }
        } else if let dot = next.firstIndex(of: "."), next.distance(from: dot, to: next.endIndex) > 2 {
            return
        } else if next.filter(\.isNumber).count >= 5 {
            return
        }
        next += digit
        if next.count > 1, next.hasPrefix("0"), !next.hasPrefix("0.") { next.removeFirst() }
        set(next)
    }

    func backspace() {
        Haptics.tap()
        set(fresh ? "" : String(text.dropLast()))
    }

    func step(_ direction: Double) {
        guard let field = active else { return }
        Haptics.select()
        let base = field.value.wrappedValue ?? field.placeholder ?? 0
        let stepped = max(((base + direction * field.step) / field.step).rounded() * field.step, 0)
        text = Self.format(stepped)
        field.value.wrappedValue = stepped
        fresh = true
    }

    /// Moves to the next field in reading order, or closes the pad after the last one.
    func next() {
        guard let current = active else { return }
        Haptics.select()
        let following = registry.values
            .filter { $0.order.lexicographicallyPrecedes(current.order) == false && $0.order != current.order }
            .min { $0.order.lexicographicallyPrecedes($1.order) }
        if let following { focus(following) } else { close() }
    }

    /// Ticks the set the active field belongs to and jumps to the next set's first field.
    func completeSet() {
        guard let current = active, let complete = current.complete else { return }
        if !current.isCompleted() { complete() }
        let nextSet = registry.values
            .filter { $0.order.count == 3 && current.order.count == 3 && $0.order[0] == current.order[0]
                && $0.order[1] > current.order[1] && !$0.isCompleted() }
            .min { $0.order.lexicographicallyPrecedes($1.order) }
        if let nextSet { focus(nextSet) } else { close() }
    }

    private func set(_ new: String) {
        guard let field = active else { return }
        text = new
        fresh = false
        field.value.wrappedValue = Double(new)
    }

    static func format(_ value: Double) -> String {
        WeightUnit.format(value).replacingOccurrences(of: ",", with: "")
    }
}

extension EnvironmentValues {
    @Entry var keypad: KeypadController?
}

/// The pad itself, shown at the bottom of the logger while a field is active.
struct KeypadPanel: View {
    let controller: KeypadController
    var restEnd: Date?

    var body: some View {
        if let field = controller.active {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(field.title).font(.system(size: TypeScale.size(13), weight: .semibold)).foregroundStyle(Theme.ash)
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(controller.text.isEmpty ? (field.placeholder.map(KeypadController.format) ?? "0") : controller.text)
                                .font(.number(26, .heavy))
                                .foregroundStyle(controller.text.isEmpty ? Theme.ash : Theme.chalk)
                                .contentTransition(.numericText())
                            Text(field.unit).font(.system(size: TypeScale.size(15), weight: .semibold)).foregroundStyle(Theme.ash)
                        }
                    }
                    Spacer()
                    if let restEnd, restEnd > .now {
                        HStack(spacing: 5) {
                            Image(systemName: "timer")
                            Text(timerInterval: Date.now...restEnd, countsDown: true).monospacedDigit()
                        }
                        .font(.system(size: TypeScale.size(14), weight: .bold))
                        .foregroundStyle(Theme.signalText)
                    }
                    if field.complete != nil {
                        Button {
                            controller.completeSet()
                        } label: {
                            Label(field.isCompleted() ? "Next set" : "Complete set", systemImage: "checkmark")
                                .font(.system(size: TypeScale.size(14), weight: .bold))
                                .foregroundStyle(Theme.ink)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 40)
                                .background(Theme.chalk, in: Capsule())
                        }
                        .buttonStyle(.pressable)
                    }
                }
                .padding(.horizontal, 4)

                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow {
                        digit("1"); digit("2"); digit("3")
                        key(label: "−\(KeypadController.format(field.step))", tint: Theme.steel) { controller.step(-1) }
                            .accessibilityLabel("Minus \(KeypadController.format(field.step))")
                    }
                    GridRow {
                        digit("4"); digit("5"); digit("6")
                        key(label: "+\(KeypadController.format(field.step))", tint: Theme.steel) { controller.step(1) }
                            .accessibilityLabel("Plus \(KeypadController.format(field.step))")
                    }
                    GridRow {
                        digit("7"); digit("8"); digit("9")
                        key(icon: "delete.left", tint: Theme.steel) { controller.backspace() }
                            .accessibilityLabel("Delete")
                    }
                    GridRow {
                        if field.decimals { digit(".") } else { Color.clear.frame(height: 52) }
                        digit("0")
                        key(icon: "keyboard.chevron.compact.down", tint: Theme.steel) { controller.close() }
                            .accessibilityLabel("Hide keypad")
                        key(label: "Next", tint: Theme.chalk, text: Theme.ink) { controller.next() }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 14)
            .padding(.bottom, 6)
            // The panel runs to the bottom edge of the screen, under the home indicator,
            // so nothing behind it shows through.
            .background(alignment: .top) {
                UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                    .fill(Theme.raised)
                    .overlay(UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                        .strokeBorder(Theme.rule))
                    .shadow(color: .black.opacity(0.14), radius: 24, y: -4)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
    }

    private func digit(_ d: String) -> some View {
        key(label: d, tint: Theme.steel.opacity(0.55), big: true) { controller.key(d) }
    }

    private func key(label: String? = nil, icon: String? = nil, tint: Color, text: Color = Theme.chalk, big: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let label {
                    Text(label).font(big ? .number(24, .semibold) : .system(size: TypeScale.size(16), weight: .bold).monospacedDigit())
                } else if let icon {
                    Image(systemName: icon).font(.system(size: 19, weight: .semibold))
                }
            }
            .foregroundStyle(text)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 52)
            .background(tint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(KeyStyle())
    }
}

private struct KeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? 0.12 : 0)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// How much the ± keys change a weight, by equipment.
enum WeightStep {
    static func step(equipment: String?, unit: WeightUnit) -> Double {
        switch (equipment, unit) {
        case ("barbell", .kg), ("plate", .kg), ("ez_bar", .kg), ("trap_bar", .kg): 2.5
        case ("dumbbell", .kg), ("kettlebell", .kg): 2
        case (_, .kg): 5
        case ("machine", .lb), ("cable", .lb): 10
        case (_, .lb): 5
        }
    }
}

/// Where a number field sits in the logger, for the keypad. NumberField adds its value and placeholder.
struct KeypadMeta {
    let id: AnyHashable
    let order: [Int]
    let scrollID: AnyHashable
    let title: String
    let unit: String
    let step: Double
    let complete: (() -> Void)?
    let isCompleted: () -> Bool
}

/// The set a row of fields belongs to.
struct KeypadSlot {
    let exerciseOrder: Int
    let setIndex: Int
    let title: String
    let equipment: String?
    let complete: () -> Void
    let isCompleted: () -> Bool

    func meta(_ set: WorkoutSet, column: Int, unit: String, step: Double) -> KeypadMeta {
        KeypadMeta(id: "\(set.persistentModelID.hashValue)-\(column)", order: [exerciseOrder, setIndex, column],
                   scrollID: set.persistentModelID, title: title, unit: unit, step: step,
                   complete: complete, isCompleted: isCompleted)
    }
}
