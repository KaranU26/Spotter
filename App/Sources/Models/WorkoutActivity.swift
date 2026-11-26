import ActivityKit
import Foundation

/// Starts, updates and ends the workout's Live Activity. Does nothing if the user turned Live Activities off.
@MainActor
final class WorkoutActivity {
    private var activity: Activity<WorkoutActivityAttributes>?

    func start(workout: Workout, state: WorkoutActivityAttributes.ContentState) {
        endAll()
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = WorkoutActivityAttributes(workoutName: workout.name, startedAt: workout.startedAt)
        activity = try? Activity.request(attributes: attributes, content: .init(state: state, staleDate: nil))
    }

    /// After a relaunch: pick up the running activity, or start one for the open workout.
    func resume(workout: Workout, state: WorkoutActivityAttributes.ContentState) {
        if let running = Activity<WorkoutActivityAttributes>.activities.first {
            activity = running
            update(state)
        } else {
            start(workout: workout, state: state)
        }
    }

    func update(_ state: WorkoutActivityAttributes.ContentState) {
        guard let id = activity?.id else { return }
        let content = ActivityContent(state: state, staleDate: nil)
        // Activity isn't Sendable, so look it up again off the main actor by id.
        Task.detached {
            for running in Activity<WorkoutActivityAttributes>.activities where running.id == id {
                await running.update(content)
            }
        }
    }

    func end() {
        endAll()
        activity = nil
    }

    private func endAll() {
        Task.detached {
            for running in Activity<WorkoutActivityAttributes>.activities {
                await running.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
