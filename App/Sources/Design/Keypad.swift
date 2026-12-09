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
        /// Sort key: exercise order, set order, column. Read from the model when asked, so a reorder or removal can't
        /// leave a stale position on a field whose row has scrolled away.
        let position: () -> [Int]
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
        let placeholder: () -> Double?
        let complete: (() -> Void)?
        let isCompleted: () -> Bool
        /// False once the set the field edits has been deleted or detached from its workout.
        let isAlive: () -> Bool

        var order: [Int] { position() }
    }

    /// The decimal mark the pad types and shows.
    let decimalSeparator: String

    init(decimalSeparator: String = EditableNumber.decimalSeparator()) {
        self.decimalSeparator = decimalSeparator
    }

    // Rows re-register their fields with fresh closures on most redraws. Those go to `current` and `registry`, which
    // views don't observe; the observed properties below change only when focus moves, so typing or re-registering
    // doesn't redraw every set row.

    /// The field shown in the pad's header. Replaced only on focus, or when its header text changes.
    private(set) var active: Field?
    /// Which field is being edited. Set rows compare against this.
    private(set) var activeID: AnyHashable?
    /// The active field's row, for scrolling it into view.
    private(set) var activeScrollID: AnyHashable?
    /// Whether the pad is showing.
    private(set) var isOpen = false
    private(set) var text = ""
    /// The next digit replaces the number rather than adding to it.
    private(set) var fresh = true
    /// The active field with its latest closures.
    @ObservationIgnored private(set) var current: Field?
    @ObservationIgnored private var registry: [AnyHashable: Field] = [:]

    func register(_ field: Field) {
        registry[field.id] = field
        guard current?.id == field.id else { return }
        current = field
        if let shown = active, shown.title != field.title || shown.unit != field.unit || shown.decimals != field.decimals {
            active = field
        }
    }

    /// Points the observed state at `field` (nil closes the pad), assigning only what changed.
    private func setActive(_ field: Field?) {
        current = field
        active = field
        if activeID != field?.id { activeID = field?.id }
        if activeScrollID != field?.scrollID { activeScrollID = field?.scrollID }
        if isOpen != (field != nil) { isOpen = field != nil }
    }

    func unregister(_ id: AnyHashable) {
        registry[id] = nil
    }

    func focus(_ field: Field) {
        Haptics.select()
        register(field)
        withAnimation(Motion.snappy) {
            setActive(field)
            text = field.value.wrappedValue.map { format($0) } ?? ""
            fresh = true
        }
    }

    func close() {
        guard isOpen else { return }
        withAnimation(Motion.snappy) { setActive(nil) }
    }

    /// Closes the pad if the active field's set has gone.
    func closeIfDetached() {
        if let current, !current.isAlive() { close() }
    }

    /// The active field, or nil (closing the pad) when its set has been deleted.
    private func liveField() -> Field? {
        guard let field = current else { return nil }
        guard field.isAlive() else { close(); return nil }
        return field
    }

    /// `digit` is "0"–"9", or "." for the decimal key (which types the locale's mark).
    func key(_ digit: String) {
        guard let field = liveField() else { return }
        Haptics.tap()
        var next = fresh ? "" : text
        if digit == "." {
            guard field.decimals, !next.contains(decimalSeparator) else { return }
            if next.isEmpty { next = "0" }
            next += decimalSeparator
        } else {
            if let mark = next.firstIndex(of: Character(decimalSeparator)), next.distance(from: mark, to: next.endIndex) > 2 {
                return
            } else if next.filter(\.isNumber).count >= 5 {
                return
            }
            next += digit
        }
        if next.count > 1, next.hasPrefix("0"), !next.hasPrefix("0" + decimalSeparator) { next.removeFirst() }
        set(next)
    }

    func backspace() {
        guard liveField() != nil else { return }
        Haptics.tap()
        set(fresh ? "" : String(text.dropLast()))
    }

    func step(_ direction: Double) {
        guard let field = liveField() else { return }
        Haptics.select()
        let base = field.value.wrappedValue ?? field.placeholder() ?? 0
        let stepped = max(((base + direction * field.step) / field.step).rounded() * field.step, 0)
        text = format(stepped)
        field.value.wrappedValue = stepped
        fresh = true
    }

    /// Moves to the next field in reading order, or closes the pad after the last one.
    func next() {
        guard let current = liveField() else { return }
        Haptics.select()
        let following = registry.values
            .filter { $0.isAlive() }
            .filter { $0.order.lexicographicallyPrecedes(current.order) == false && $0.order != current.order }
            .min { $0.order.lexicographicallyPrecedes($1.order) }
        if let following { focus(following) } else { close() }
    }

    /// Ticks the set the active field belongs to and jumps to the next set's first field.
    func completeSet() {
        guard let current = liveField(), let complete = current.complete else { return }
        if !current.isCompleted() { complete() }
        let nextSet = registry.values
            .filter { $0.isAlive() }
            .filter { $0.order.count == 3 && current.order.count == 3 && $0.order[0] == current.order[0]
                && $0.order[1] > current.order[1] && !$0.isCompleted() }
            .min { $0.order.lexicographicallyPrecedes($1.order) }
        if let nextSet { focus(nextSet) } else { close() }
    }

    private func set(_ new: String) {
        guard let field = current else { return }
        text = new
        fresh = false
        field.value.wrappedValue = EditableNumber.parse(new)
    }

    /// Editable text for a value, with this pad's decimal mark.
    func format(_ value: Double) -> String {
        EditableNumber.format(value, separator: decimalSeparator)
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
                            Text(controller.text.isEmpty ? (field.placeholder().map { controller.format($0) } ?? "0") : controller.text)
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
                            Text(timerInterval: restEnd.countdownRange(), countsDown: true).monospacedDigit()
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
                        key(label: "−\(controller.format(field.step))", tint: Theme.steel) { controller.step(-1) }
                            .accessibilityLabel("Minus \(controller.format(field.step))")
                    }
                    GridRow {
                        digit("4"); digit("5"); digit("6")
                        key(label: "+\(controller.format(field.step))", tint: Theme.steel) { controller.step(1) }
                            .accessibilityLabel("Plus \(controller.format(field.step))")
                    }
                    GridRow {
                        digit("7"); digit("8"); digit("9")
                        key(icon: "delete.left", tint: Theme.steel) { controller.backspace() }
                            .accessibilityLabel("Delete")
                    }
                    GridRow {
                        if field.decimals { digit(".", label: controller.decimalSeparator).accessibilityLabel("Decimal point") } else { Color.clear.frame(height: 52) }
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

    private func digit(_ d: String, label: String? = nil) -> some View {
        key(label: label ?? d, tint: Theme.steel.opacity(0.55), big: true) { controller.key(d) }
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
    let position: () -> [Int]
    let scrollID: AnyHashable
    let title: String
    let unit: String
    let step: Double
    let complete: (() -> Void)?
    let isCompleted: () -> Bool
    let isAlive: () -> Bool
    /// Changes when the closures above should be refreshed (the matched previous set loaded or changed).
    let refreshKey: String
    /// The previous session's value for this field, looked up when used (nil when the slot has no lookup).
    let placeholderValue: (() -> Double?)?
}

/// The set a row of fields belongs to.
struct KeypadSlot {
    let exerciseOrder: Int
    let setIndex: Int
    let title: String
    let equipment: String?
    let complete: () -> Void
    let isCompleted: () -> Bool
    /// Identity of the matched previous set; `complete` fills empty values from it.
    var previousKey = "none"
    /// The matching previous set as the exercise is now, not as it was when the row rendered.
    let currentPrevious: () -> WorkoutSet?

    func meta(_ set: WorkoutSet, column: Int, unit: String, step: Double,
              previousValue: @escaping (WorkoutSet) -> Double?) -> KeypadMeta {
        let currentPrevious = self.currentPrevious
        let (exerciseOrder, setIndex) = (self.exerciseOrder, self.setIndex)
        let position: () -> [Int] = {
            // `order` is kept contiguous by WorkoutEditor on every add, move and remove.
            if set.isAttached, let exercise = set.exercise { return [exercise.order, set.order, column] }
            return [exerciseOrder, setIndex, column]
        }
        return KeypadMeta(id: "\(set.rowID)-\(column)", position: position,
                   scrollID: set.rowID, title: title, unit: unit, step: step,
                   complete: complete, isCompleted: isCompleted, isAlive: { set.isAttached },
                   refreshKey: "\(previousKey)|\(column)",
                   placeholderValue: { currentPrevious().flatMap(previousValue) })
    }
}
