import ActivityKit
import SwiftUI
import WidgetKit

@main
struct LiftWidgetsBundle: WidgetBundle {
    var body: some Widget {
        WorkoutLiveActivity()
        ProgressWidget()
        LockScreenWidget()
    }
}

/// Plate yellow, matching the app's Theme.signal.
let accent = Color(red: 1.0, green: 0.78, blue: 0.17)

/// The workout in progress on the Lock Screen and in the Dynamic Island:
/// elapsed time, current exercise, and a countdown while resting.
struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            LockScreenView(attributes: context.attributes, state: context.state, isStale: context.isStale)
                .activityBackgroundTint(Color.black.opacity(0.75))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            let resting = state.isResting(now: .now, isStale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text(context.attributes.workoutName).lineLimit(1)
                    } icon: {
                        Image(systemName: "dumbbell.fill").foregroundStyle(accent)
                    }
                    .font(.subheadline.weight(.semibold))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.startedAt, style: .timer)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 70)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    RestOrExercise(state: state, isStale: context.isStale)
                }
            } compactLeading: {
                Image(systemName: resting ? "timer" : "dumbbell.fill")
                    .foregroundStyle(accent)
            } compactTrailing: {
                if let start = state.restStart, let end = state.restEnd, resting {
                    Text(timerInterval: start...end, countsDown: true)
                        .monospacedDigit()
                        .frame(maxWidth: 44)
                        .foregroundStyle(accent)
                } else {
                    Text(context.attributes.startedAt, style: .timer)
                        .monospacedDigit()
                        .frame(maxWidth: 52)
                }
            } minimal: {
                Image(systemName: resting ? "timer" : "dumbbell.fill")
                    .foregroundStyle(accent)
            }
        }
    }
}

struct LockScreenView: View {
    let attributes: WorkoutActivityAttributes
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(attributes.workoutName, systemImage: "dumbbell.fill")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                Text(attributes.startedAt, style: .timer)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 80)
            }
            RestOrExercise(state: state, isStale: isStale)
        }
        .padding(16)
    }
}

/// Rest countdown with a progress bar, or the current exercise when not resting.
struct RestOrExercise: View {
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        if let start = state.restStart, let end = state.restEnd, state.isResting(now: .now, isStale: isStale) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Rest").font(.subheadline).foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    Text(timerInterval: start...end, countsDown: true)
                        .font(.title.bold().monospacedDigit())
                        .foregroundStyle(accent)
                        .multilineTextAlignment(.trailing)
                }
                ProgressView(timerInterval: start...end, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                    .tint(accent)
                if !state.exercise.isEmpty {
                    Text("Next: \(state.exercise)").font(.caption).foregroundStyle(.white.opacity(0.7))
                }
            }
        } else {
            HStack {
                Text(state.exercise.isEmpty ? "Workout in progress" : state.exercise)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer()
                Text("\(state.setsDone) set\(state.setsDone == 1 ? "" : "s") done")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
    }
}
