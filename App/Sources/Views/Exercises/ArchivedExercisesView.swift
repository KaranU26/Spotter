import SwiftData
import SwiftUI

/// Custom exercises that were archived because workouts or routines still use them.
struct ArchivedExercisesView: View {
    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.modelContext) private var context
    @Environment(\.overlay) private var overlay

    var body: some View {
        List {
            if catalog.archived.isEmpty {
                Text("No archived exercises.")
                    .foregroundStyle(Theme.ash)
                    .listRowBackground(Color.clear)
            }
            ForEach(catalog.archived) { info in
                NavigationLink {
                    ExerciseDetailView(info: info, showsStart: false)
                } label: {
                    ExerciseRow(info: info)
                }
                .swipeActions(edge: .trailing) {
                    Button("Restore") { restore(info) }
                        .tint(Theme.accent)
                }
            }
        }
        .inkList()
        .navigationTitle("Archived Exercises")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func restore(_ info: ExerciseInfo) {
        let id = info.id
        guard let custom = try? context.fetch(FetchDescriptor<CustomExercise>(predicate: #Predicate { $0.id == id })).first else {
            overlay.toast("Couldn't find \(info.name)", icon: "exclamationmark")
            return
        }
        custom.isArchived = false
        do {
            try context.save()
        } catch {
            custom.isArchived = true
            overlay.toast("Couldn't restore \(info.name)", icon: "exclamationmark")
            return
        }
        catalog.reloadCustom(from: context)
    }
}
