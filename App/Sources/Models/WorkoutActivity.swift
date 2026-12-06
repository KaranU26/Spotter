import ActivityKit
import Foundation

/// Starts, updates and ends the workout's Live Activity. Does nothing if the user turned Live Activities off.
/// ActivityKit calls are async and unordered, so every call goes through one queue and runs after the one before it.
@MainActor
final class WorkoutActivity {
    private var activity: Activity<WorkoutActivityAttributes>?
    private var tail: Task<Void, Never>?
    /// The open workout's identity and latest state, or nil when none is open. Set by the session; used to decide
    /// whether a retry after a failed request still applies, and what to show.
    var current: (@MainActor () -> (id: UUID?, state: WorkoutActivityAttributes.ContentState)?)?

    /// Runs `operation` after every previously enqueued one finishes.
    private func enqueue(_ operation: @escaping @Sendable () async -> Void) {
        let previous = tail
        tail = Task.detached {
            await previous?.value
            await operation()
        }
    }

    /// Pure: the content to send. Stale at the end of a rest, so the Lock Screen drops the countdown even if the app
    /// is suspended when the rest ends.
    nonisolated static func content(_ state: WorkoutActivityAttributes.ContentState) -> ActivityContent<WorkoutActivityAttributes.ContentState> {
        ActivityContent(state: state, staleDate: state.restEnd)
    }

    func start(workout: Workout, state: WorkoutActivityAttributes.ContentState) {
        // Only activities that exist now are ended; the one requested below can never be among them.
        let stale = Activity<WorkoutActivityAttributes>.activities.map(\.id)
        end(ids: stale)
        activity = nil
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = WorkoutActivityAttributes(workoutName: workout.name, startedAt: workout.startedAt)
        do {
            activity = try Activity.request(attributes: attributes, content: Self.content(state))
        } catch {
            // Often the old activities still hold the slots; retry once the queued cleanup has run.
            print("⚠️ Couldn't start the Live Activity, retrying: \(error)")
            let wanted = workout.uuid
            enqueue { [weak self] in await self?.retryRequest(attributes: attributes, workoutID: wanted) }
        }
    }

    private func retryRequest(attributes: WorkoutActivityAttributes, workoutID: UUID?) {
        guard activity == nil, let now = current?(), now.id == workoutID else { return }
        do {
            activity = try Activity.request(attributes: attributes, content: Self.content(now.state))
        } catch {
            print("⚠️ Couldn't start the Live Activity: \(error)")
        }
    }

    /// After a relaunch: pick up the running activity, or start one for the open workout.
    func resume(workout: Workout, state: WorkoutActivityAttributes.ContentState) {
        let running = Activity<WorkoutActivityAttributes>.activities
        if let first = running.first {
            activity = first
            end(ids: running.dropFirst().map(\.id))
            update(state)
        } else {
            start(workout: workout, state: state)
        }
    }

    func update(_ state: WorkoutActivityAttributes.ContentState) {
        guard let id = activity?.id else { return }
        let content = Self.content(state)
        // Activity isn't Sendable, so look it up again by id inside the queued operation.
        enqueue {
            for running in Activity<WorkoutActivityAttributes>.activities where running.id == id {
                await running.update(content)
            }
        }
    }

    func end() {
        end(ids: Activity<WorkoutActivityAttributes>.activities.map(\.id))
        activity = nil
    }

    private func end(ids: [String]) {
        guard !ids.isEmpty else { return }
        enqueue {
            for running in Activity<WorkoutActivityAttributes>.activities where ids.contains(running.id) {
                await running.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
