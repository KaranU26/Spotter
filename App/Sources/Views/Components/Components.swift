import SwiftUI

/// Big number with a small label under it.
struct StatTile: View {
    let title: String
    let value: String
    var systemImage: String?
    var size: CGFloat = 20
    var tint: Color = Theme.chalk

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            // A trailing unit ("142,718 kg") is set smaller and lighter, so the number carries the tile.
            let parts = Self.split(value)
            let number = Text(parts.number).font(.number(size, .bold)).foregroundStyle(tint)
            let unit = Text(parts.unit.map { " " + $0 } ?? "").font(.system(size: TypeScale.size(size * 0.62), weight: .semibold))
                .foregroundStyle(Theme.ash)
            Text("\(number)\(unit)")
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            HStack(spacing: 4) {
                if let systemImage { Image(systemName: systemImage).foregroundStyle(Theme.signal) }
                Text(title)
            }
            .font(.system(size: TypeScale.size(13), weight: .medium))
            .foregroundStyle(Theme.ash)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "142,718 kg" → ("142,718", "kg"). Only a final all-letter word counts as a unit, so "21h 1m" stays whole.
    static func split(_ value: String) -> (number: String, unit: String?) {
        guard let space = value.lastIndex(of: " ") else { return (value, nil) }
        let tail = value[value.index(after: space)...]
        guard !tail.isEmpty, tail.allSatisfy(\.isLetter), value[..<space].contains(where: \.isNumber) else { return (value, nil) }
        return (String(value[..<space]), String(tail))
    }
}

/// Small capsule tag, e.g. "Barbell".
struct TagLabel: View {
    let text: String
    var highlighted = false

    var body: some View {
        Text(text)
            .font(.system(size: TypeScale.size(13), weight: .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(highlighted ? Theme.chalk : Theme.steel, in: Capsule())
            .foregroundStyle(highlighted ? Theme.ink : Theme.chalk)
    }
}

/// Filter chip that opens an in-app list of options.
struct FilterMenu: View {
    let title: String
    let options: [String]
    let label: (String) -> String
    @Binding var selection: String?

    @Environment(\.overlay) private var overlay

    var body: some View {
        Button {
            let choices = [Choice<String?>(nil, "All")] + options.map { Choice(Optional($0), label($0)) }
            overlay.choose(title, options: choices, selected: selection) { value in
                withAnimation(Motion.snappy) { selection = value }
            }
        } label: {
            HStack(spacing: 5) {
                Text(selection.map(label) ?? title)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
            }
            .font(.system(size: TypeScale.size(14), weight: .semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(selection == nil ? Color.clear : Theme.chalk, in: Capsule())
            .overlay(Capsule().strokeBorder(selection == nil ? Theme.ash.opacity(0.45) : Color.clear, lineWidth: 1))
            .foregroundStyle(selection == nil ? Theme.chalk : Theme.ink)
        }
        .buttonStyle(.pressable)
    }
}

/// Section of a card-style screen.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .cardSurface()
    }
}

/// Exercise name and what it works, with thumbnail.
struct ExerciseRow: View {
    let info: ExerciseInfo
    var subtitle: String?
    var thumbnail: CGFloat = 48

    var body: some View {
        HStack(spacing: 14) {
            ExerciseThumbnail(info: info, size: thumbnail)
            VStack(alignment: .leading, spacing: 3) {
                Text(info.name)
                    .font(.system(size: TypeScale.size(16), weight: .semibold))
                    .foregroundStyle(Theme.chalk)
                if let subtitle {
                    Text(subtitle).font(.system(size: TypeScale.size(14))).foregroundStyle(Theme.ash)
                } else {
                    ExerciseMeta(info: info)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// "Chest  Barbell": muscle in light grey, equipment dimmer. Custom exercises say so.
struct ExerciseMeta: View {
    let info: ExerciseInfo

    var body: some View {
        HStack(spacing: 8) {
            Text(info.muscleName).foregroundStyle(Theme.chalk.opacity(0.7))
            Text(info.equipmentName).foregroundStyle(Theme.ash)
            if info.isCustom { Text("Custom").foregroundStyle(Theme.signalText) }
        }
        .font(.system(size: TypeScale.size(14)))
        .lineLimit(1)
    }
}

/// Monday-first week of dots: filled for days trained, ringed for today.
struct WeekStrip: View {
    let workouts: [Workout]
    var streak: Int

    var body: some View {
        let calendar = Calendar.current
        let start = calendar.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        let trained = Set(workouts.map { calendar.startOfDay(for: $0.startedAt) })
        HStack(spacing: 0) {
            ForEach(days, id: \.self) { day in
                let done = trained.contains(calendar.startOfDay(for: day))
                let today = calendar.isDateInToday(day)
                VStack(spacing: 7) {
                    Text(day.formatted(.dateTime.weekday(.narrow)))
                        .font(.system(size: TypeScale.size(12), weight: .semibold))
                        .foregroundStyle(today ? Theme.chalk : Theme.ash)
                    ZStack {
                        Circle().fill(done ? Theme.signal : Theme.steel)
                        if today && !done { Circle().strokeBorder(Theme.chalk, lineWidth: 2) }
                        if done {
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(Theme.ink)
                        }
                    }
                    .frame(width: 26, height: 26)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide))), \(done ? "trained" : "rest")")
            }
            VStack(alignment: .trailing, spacing: 1) {
                Text("\(streak)")
                    .font(.number(26, .heavy))
                    .foregroundStyle(streak > 0 ? Theme.signal : Theme.ash)
                    .contentTransition(.numericText())
                Text("week streak")
                    .font(.system(size: TypeScale.size(12), weight: .medium))
                    .foregroundStyle(Theme.ash)
            }
            .padding(.leading, 12)
            .accessibilityElement(children: .combine)
        }
    }
}

extension View {
    /// Hides the keyboard from anywhere.
    func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
