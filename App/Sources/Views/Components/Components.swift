import SwiftUI

/// Small label + value tile.
struct StatTile: View {
    let title: String
    let value: String
    var systemImage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Rounded grey capsule tag, e.g. "Barbell".
struct TagLabel: View {
    let text: String
    var highlighted = false

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(highlighted ? Theme.accent.opacity(0.2) : Color.white.opacity(0.08), in: Capsule())
            .foregroundStyle(highlighted ? Theme.accent : .secondary)
    }
}

/// Filter chip with a menu of options.
struct FilterMenu: View {
    let title: String
    let options: [String]
    let label: (String) -> String
    @Binding var selection: String?

    var body: some View {
        Menu {
            Button("All") { selection = nil }
            Divider()
            ForEach(options, id: \.self) { option in
                Button {
                    selection = option
                } label: {
                    if selection == option {
                        Label(label(option), systemImage: "checkmark")
                    } else {
                        Text(label(option))
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(selection.map(label) ?? title)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(selection == nil ? Color.white.opacity(0.08) : Theme.accent.opacity(0.22), in: Capsule())
            .foregroundStyle(selection == nil ? Color.primary : Theme.accent)
        }
    }
}

/// Section of a card-style screen.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// Exercise name + summary line, with thumbnail.
struct ExerciseRow: View {
    let info: ExerciseInfo
    var subtitle: String?

    var body: some View {
        HStack(spacing: 12) {
            ExerciseThumbnail(info: info, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Text(subtitle ?? "\(info.isCustom ? "Custom · " : "")\(info.equipmentName) · \(info.muscleName)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

extension View {
    /// Hides the keyboard from anywhere.
    func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
