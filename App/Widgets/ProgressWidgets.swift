import SwiftUI
import WidgetKit

nonisolated struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let isPlaceholder: Bool
}

/// Reads the snapshot the app wrote. The app reloads widgets whenever it changes; this also
/// refreshes after midnight so "this week" and "last workout" stay right without the app opening.
nonisolated struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: .placeholder, isPlaceholder: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(entry(preview: context.isPreview))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let tomorrow = Calendar.current.startOfDay(for: .now.addingTimeInterval(86_400)).addingTimeInterval(60)
        completion(Timeline(entries: [entry(preview: false)], policy: .after(tomorrow)))
    }

    private func entry(preview: Bool) -> SnapshotEntry {
        if let snapshot = WidgetSnapshot.load() {
            return SnapshotEntry(date: .now, snapshot: snapshot.rolledOver(to: .now), isPlaceholder: false)
        }
        return SnapshotEntry(date: .now, snapshot: .placeholder, isPlaceholder: preview)
    }
}

extension WidgetSnapshot {
    /// If the week has changed since the app last wrote this, start a fresh week.
    nonisolated func rolledOver(to now: Date) -> WidgetSnapshot {
        let calendar = Calendar.current
        guard let first = week.first?.date, !calendar.isDate(first, equalTo: now, toGranularity: .weekOfYear),
              let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return self }
        var copy = self
        copy.week = (0..<7).compactMap { i in calendar.date(byAdding: .day, value: i, to: start).map { Day(date: $0, trained: false) } }
        copy.workoutsThisWeek = 0
        copy.volumeThisWeek = 0
        return copy
    }
}

// MARK: - Home Screen

struct ProgressWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LiftProgress", provider: SnapshotProvider()) { entry in
            ProgressWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color(white: 0.1) }
        }
        .configurationDisplayName("Training")
        .description("Your week streak, this week's workouts and your next routine.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct ProgressWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let s = entry.snapshot
        switch family {
        case .systemMedium:
            HStack(spacing: 16) {
                summary(s)
                Divider().overlay(Color.white.opacity(0.15))
                nextUp(s)
            }
        default:
            summary(s)
                .widgetURL(LiftLink.open)
        }
    }

    private func summary(_ s: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: "flame.fill").foregroundStyle(.orange)
                Text("\(s.streak) week\(s.streak == 1 ? "" : "s")").font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(s.workoutsThisWeek)")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                Text(s.workoutsThisWeek == 1 ? "workout this week" : "workouts this week")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer(minLength: 0)
            WeekDots(days: s.week)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func nextUp(_ s: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let active = s.activeWorkoutName, let since = s.activeSince {
                Text("IN PROGRESS").font(.caption2.weight(.bold)).foregroundStyle(accent)
                Text(active).font(.headline).foregroundStyle(.white).lineLimit(2)
                Text(since, style: .timer).font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                Spacer(minLength: 0)
                Link(destination: LiftLink.open) { pill("Resume", systemImage: "play.fill") }
            } else {
                if let last = s.last {
                    Text("LAST").font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.5))
                    Text(last.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    Text("\(last.date.formatted(.relative(presentation: .named))) · \(last.sets) sets")
                        .font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let next = s.upNext {
                    Link(destination: LiftLink.start(routine: next.id)) { pill("Start \(next.name)", systemImage: "play.fill") }
                } else {
                    Link(destination: LiftLink.start(routine: nil)) { pill("Start workout", systemImage: "plus") }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pill(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(accent, in: Capsule())
            .foregroundStyle(.white)
    }
}

/// Seven dots for this week, filled on training days, outlined today.
struct WeekDots: View {
    let days: [WidgetSnapshot.Day]

    var body: some View {
        HStack(spacing: 5) {
            ForEach(days, id: \.date) { day in
                let today = Calendar.current.isDateInToday(day.date)
                VStack(spacing: 3) {
                    Circle()
                        .fill(day.trained ? accent : Color.white.opacity(0.12))
                        .overlay(Circle().strokeBorder(today ? Color.white.opacity(0.8) : .clear, lineWidth: 1.5))
                        .frame(width: 11, height: 11)
                    Text(day.date.formatted(.dateTime.weekday(.narrow)))
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.white.opacity(today ? 0.9 : 0.45))
                }
            }
        }
    }
}

// MARK: - Lock Screen

struct LockScreenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LiftLockScreen", provider: SnapshotProvider()) { entry in
            LockScreenWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
                .widgetURL(LiftLink.open)
        }
        .configurationDisplayName("Training")
        .description("Week streak and workouts this week.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct LockScreenWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let s = entry.snapshot
        switch family {
        case .accessoryCircular:
            Gauge(value: Double(min(s.workoutsThisWeek, 7)), in: 0...7) {
                Image(systemName: "dumbbell.fill")
            } currentValueLabel: {
                Text("\(s.workoutsThisWeek)")
            }
            .gaugeStyle(.accessoryCircularCapacity)
        case .accessoryInline:
            Label("\(s.streak)-week streak · \(s.workoutsThisWeek) this week", systemImage: "flame.fill")
        default:
            VStack(alignment: .leading, spacing: 2) {
                Label("\(s.streak)-week streak", systemImage: "flame.fill")
                    .font(.headline)
                    .widgetAccentable()
                Text("\(s.workoutsThisWeek) workout\(s.workoutsThisWeek == 1 ? "" : "s") · \(s.volumeText)")
                    .font(.caption)
                if let next = s.upNext {
                    Text("Next: \(next.name)").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

#Preview(as: .systemMedium) {
    ProgressWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .placeholder, isPlaceholder: false)
}
