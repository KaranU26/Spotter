import SwiftUI

/// Screens pushed by value in the History and Profile stacks. Each stack registers `routeDestinations()` once, at its
/// root, so a screen reachable from both (Calendar, a workout) is never registered twice or pushed by closure.
enum Route: Hashable {
    case calendar
    case yearRecap(Int)
    case measurements
    case measurement(MeasurementKind)
    case muscleMap
    case settings
    case archivedExercises
    /// An archived exercise's page, without the Start button.
    case archivedExercise(ExerciseInfo)
}

extension View {
    /// Every destination the History and Profile stacks can push.
    func routeDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .calendar: CalendarView()
            case .yearRecap(let year): YearRecapView(year: year)
            case .measurements: MeasurementsView()
            case .measurement(let kind): MeasurementDetailView(kind: kind)
            case .muscleMap: MuscleMapView()
            case .settings: SettingsView()
            case .archivedExercises: ArchivedExercisesView()
            case .archivedExercise(let info): ExerciseDetailView(info: info, showsStart: false)
            }
        }
        .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
        .navigationDestination(for: ExerciseInfo.self) { ExerciseDetailView(info: $0) }
    }
}
