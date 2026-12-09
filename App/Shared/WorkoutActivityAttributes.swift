import ActivityKit
import Foundation

/// The workout in progress, as shown on the Lock Screen and in the Dynamic Island.
/// Compiled into both the app and the widget extension.
nonisolated struct WorkoutActivityAttributes: ActivityAttributes {
    nonisolated struct ContentState: Codable, Hashable {
        /// Exercise of the most recently ticked set (or the first one).
        var exercise: String
        var setsDone: Int
        /// Set while resting.
        var restStart: Date?
        var restEnd: Date?

        /// Showing a rest countdown at `now`. A stale activity (its stale date passed while the app was suspended) never is.
        func isResting(now: Date, isStale: Bool) -> Bool { !isStale && restEnd.map { $0 > now } ?? false }
    }

    var workoutName: String
    var startedAt: Date
}
