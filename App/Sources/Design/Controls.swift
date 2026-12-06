import SwiftUI

// In-app versions of the system's segmented control, toggle, search bar, settings rows and date picker.

/// Segmented control: a chalk pill slides to the chosen segment.
struct SegmentedTabs<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    var compact = false

    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, title in
                let on = value == selection
                Button {
                    guard !on else { return }
                    Haptics.select()
                    withAnimation(Motion.response(reduceMotion)) { selection = value }
                } label: {
                    Text(title)
                        .font(.system(size: TypeScale.size(compact ? 13 : 14), weight: .bold))
                        .foregroundStyle(on ? Theme.ink : Theme.ash)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: compact ? 30 : 36)
                        .background {
                            if on {
                                Capsule().fill(Theme.chalk).matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        // Compact pills are 30 pt tall but tappable over 44: pad the label out, then give the
                        // padding back to the layout so the control's look and size don't change.
                        .padding(.vertical, compact ? 7 : 0)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, compact ? -7 : 0)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.steel.opacity(0.7), in: Capsule())
    }
}

/// Toggle with a plate-yellow track when on.
struct LiftToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            Haptics.select()
            withAnimation(Motion.snappy) { configuration.isOn.toggle() }
        } label: {
            HStack {
                configuration.label
                Spacer(minLength: 12)
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? Theme.signal : Theme.steel)
                    Circle()
                        .fill(configuration.isOn ? Theme.ink : Theme.ash)
                        .padding(4)
                }
                .frame(width: 52, height: 32)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

extension ToggleStyle where Self == LiftToggleStyle {
    static var lift: LiftToggleStyle { LiftToggleStyle() }
}

/// Search field that lives in the page, not the navigation bar.
struct SearchField: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let prompt: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(focused ? Theme.chalk : Theme.ash)
            TextField(prompt, text: $text)
                .font(.system(size: TypeScale.size(16), weight: .medium))
                .foregroundStyle(Theme.chalk)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 22, height: 22)
                        .background(Theme.ash, in: Circle())
                        .minimumHitTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .transition(Motion.transition(.scale.combined(with: .opacity), reduceMotion: reduceMotion))
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .background(Theme.steel.opacity(focused ? 1 : 0.7), in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.chalk.opacity(focused ? 0.35 : 0), lineWidth: 1.5))
        .animation(Motion.snappy, value: focused)
        .animation(Motion.snappy, value: text.isEmpty)
    }
}

/// A group of settings-style rows on a card, with hairlines between them.
struct RowGroup<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).font(.display(15, .bold)).foregroundStyle(Theme.ash).padding(.leading, 6)
            }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Rectangle().fill(Theme.rule).frame(height: 1).padding(.leading, 16) }
                        row
                    }
                }
            }
            .background(Theme.iron, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            if let footer {
                Text(footer).font(.system(size: TypeScale.size(13))).foregroundStyle(Theme.ash)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
            }
        }
    }
}

/// A row with a label on the left and its value on the right, tappable.
struct ValueRow: View {
    let title: String
    var icon: String?
    let value: String
    var showsChevron = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.chalk)
                        .frame(width: 30)
                }
                Text(title).font(.system(size: TypeScale.size(16), weight: .medium)).foregroundStyle(Theme.chalk)
                Spacer(minLength: 8)
                Text(value).font(.system(size: TypeScale.size(16)).monospacedDigit()).foregroundStyle(Theme.ash).lineLimit(1)
                if showsChevron {
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.ash)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }
}

/// A plain row of content in a RowGroup, with the standard padding.
struct PlainRow<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// − value + with large targets.
struct StepperControl: View {
    let value: String
    let onDecrement: () -> Void
    let onIncrement: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            stepButton("minus", action: onDecrement).accessibilityLabel("Less")
            Text(value)
                .font(.number(16, .bold))
                .foregroundStyle(Theme.chalk)
                .frame(minWidth: 56)
                .contentTransition(.numericText())
            stepButton("plus", action: onIncrement).accessibilityLabel("More")
        }
        .background(Theme.steel, in: Capsule())
    }

    private func stepButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.select()
            withAnimation(Motion.snappy) { action() }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(Theme.chalk)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }
}

// MARK: Dates

/// Picks a day on a month grid, and optionally a time, in the app's own style.
struct DateSheet: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let initial: Date
    var includesTime = false
    var latest: Date = .now
    let onSave: (Date) -> Void

    @Environment(\.overlay) private var overlay
    @State private var day = Date.now
    @State private var month = Date.now
    @State private var hour = 18
    @State private var minute = 0

    private let calendar = Calendar.current

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(title: title, subtitle: selectedDate.formatted(date: .complete, time: includesTime ? .shortened : .omitted))
            VStack(spacing: 14) {
                HStack {
                    monthButton("chevron.left", by: -1).accessibilityLabel("Previous month")
                    Spacer()
                    Text(month.formatted(.dateTime.month(.wide).year()))
                        .font(.display(16, .bold))
                        .foregroundStyle(Theme.chalk)
                        .contentTransition(.numericText())
                    Spacer()
                    monthButton("chevron.right", by: 1)
                        .disabled(calendar.isDate(month, equalTo: latest, toGranularity: .month))
                        .accessibilityLabel("Next month")
                }
                grid
                if includesTime {
                    HStack {
                        Text("Time").font(.system(size: TypeScale.size(16), weight: .medium)).foregroundStyle(Theme.chalk)
                        Spacer()
                        StepperControl(value: String(format: "%02d", hour), onDecrement: { hour = (hour + 23) % 24 },
                                       onIncrement: { hour = (hour + 1) % 24 })
                        Text(":").font(.number(16, .bold)).foregroundStyle(Theme.ash)
                        StepperControl(value: String(format: "%02d", minute), onDecrement: { minute = (minute + 55) % 60 },
                                       onIncrement: { minute = (minute + 5) % 60 })
                    }
                }
                HStack(spacing: 10) {
                    Button("Cancel") { overlay.dismiss() }.buttonStyle(.secondary)
                    Button("Save") {
                        let date = selectedDate
                        overlay.dismiss(then: { onSave(date) })
                    }
                    .buttonStyle(.primary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
        .onAppear {
            day = initial
            month = initial
            hour = calendar.component(.hour, from: initial)
            minute = calendar.component(.minute, from: initial) / 5 * 5
        }
    }

    private var selectedDate: Date {
        let start = calendar.startOfDay(for: day)
        guard includesTime else { return start }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: start) ?? start
    }

    private func monthButton(_ icon: String, by months: Int) -> some View {
        Button {
            Haptics.select()
            withAnimation(Motion.response(reduceMotion)) { month = calendar.date(byAdding: .month, value: months, to: month) ?? month }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Theme.chalk)
                .frame(width: 36, height: 36)
                .background(Theme.steel, in: Circle())
                .minimumHitTarget()
        }
        .buttonStyle(.pressable)
    }

    private var grid: some View {
        let interval = calendar.dateInterval(of: .month, for: month)
        let first = interval?.start ?? month
        let count = calendar.range(of: .day, in: .month, for: month)?.count ?? 30
        let leading = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let ordered = Array(symbols[(calendar.firstWeekday - 1)...] + symbols[..<(calendar.firstWeekday - 1)])
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
            ForEach(Array(ordered.enumerated()), id: \.offset) { _, symbol in
                Text(symbol).font(.system(size: TypeScale.size(12), weight: .semibold)).foregroundStyle(Theme.ash).frame(height: 22)
            }
            ForEach(0..<leading, id: \.self) { _ in Color.clear.frame(height: 40) }
            ForEach(0..<count, id: \.self) { offset in
                let date = calendar.date(byAdding: .day, value: offset, to: first) ?? first
                let on = calendar.isDate(date, inSameDayAs: day)
                let future = calendar.startOfDay(for: date) > calendar.startOfDay(for: latest)
                Button {
                    Haptics.select()
                    withAnimation(Motion.snappy) { day = date }
                } label: {
                    Text("\(offset + 1)")
                        .font(.system(size: TypeScale.size(15), weight: on ? .bold : .medium).monospacedDigit())
                        .foregroundStyle(on ? Theme.ink : future ? Theme.ash.opacity(0.4) : Theme.chalk)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background {
                            if on { Circle().fill(Theme.chalk).frame(width: 40, height: 40) }
                            else if calendar.isDateInToday(date) { Circle().strokeBorder(Theme.signal, lineWidth: 1.5).frame(width: 40, height: 40) }
                        }
                }
                .buttonStyle(.plain)
                .disabled(future)
            }
        }
    }
}

/// Shows a date and opens the DateSheet.
struct DateRow: View {
    let title: String
    @Binding var date: Date
    var includesTime = false

    @Environment(\.overlay) private var overlay

    var body: some View {
        ValueRow(title: title, value: date.formatted(date: .abbreviated, time: includesTime ? .shortened : .omitted)) {
            overlay.present {
                DateSheet(title: title, initial: date, includesTime: includesTime) { date = $0 }
            }
        }
    }
}
