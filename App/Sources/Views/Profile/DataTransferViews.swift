import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Settings rows: export all workouts as CSV, import from Strong or Hevy.
struct DataTransferSection: View {
    @Environment(\.modelContext) private var context
    @Environment(ExerciseCatalog.self) private var catalog
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @Query(filter: #Predicate<Workout> { $0.endedAt != nil }) private var finished: [Workout]

    @Environment(\.overlay) private var overlay
    @State private var importing = false
    @State private var preview: ImportPreview?
    @State private var backups: [URL] = []
    /// One database export at a time.
    @State private var exporting = false

    struct ImportPreview: Identifiable {
        let id = UUID()
        let text: String
    }

    var body: some View {
        RowGroup(title: "Your data", footer: "The export has one row per set, in the same columns as Hevy's export. To move from Strong or Hevy, export a CSV from that app's settings and import it here.") {
            ValueRow(title: "Export workouts", icon: "square.and.arrow.up", value: "CSV", showsChevron: false) {
                do {
                    ShareSheet.present(try WorkoutExporter.file(finished, catalog: catalog))
                } catch {
                    overlay.toast("Couldn't export: \(error.localizedDescription)", icon: "exclamationmark")
                }
            }
            .disabled(finished.isEmpty)
            ValueRow(title: "Import from Strong or Hevy", icon: "square.and.arrow.down", value: "", showsChevron: false) {
                importing = true
            }
            ForEach(backups, id: \.self) { folder in
                ValueRow(title: "Recovered database", icon: "externaldrive.badge.timemachine",
                         value: backupDate(folder).formatted(.dateTime.day().month().year().hour().minute()),
                         showsChevron: false) {
                    shareBackup(folder)
                }
                .disabled(exporting)
            }
        }
        .task { backups = DatabaseFiles.recoveredBackups(storeURL: Database.defaultStoreURL) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText, .text]) { result in
            switch result {
            case let .success(url):
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url),
                   let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
                    afterPickerCloses { preview = ImportPreview(text: text) }
                } else {
                    afterPickerCloses { overlay.toast("Couldn't read that file", icon: "exclamationmark") }
                }
            case let .failure(failure):
                afterPickerCloses { overlay.toast(failure.localizedDescription, icon: "exclamationmark") }
            }
        }
        .sheet(item: $preview) { preview in
            ImportPreviewView(text: preview.text) { o in
                self.preview = nil
                overlay.toast("Imported \(o.workouts) workout\(o.workouts == 1 ? "" : "s"), \(o.sets) sets"
                              + (o.duplicates > 0 ? ", skipped \(o.duplicates)" : ""), icon: "square.and.arrow.down")
            }
            .overlayHost()
        }
    }

    private func backupDate(_ folder: URL) -> Date {
        DatabaseFiles.date(ofBackup: folder)
            ?? (try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
    }

    /// Zips what's inside a recovered-database folder and opens the share sheet.
    private func shareBackup(_ folder: URL) {
        guard !exporting else { return }
        exporting = true
        Task {
            defer { exporting = false }
            do {
                let zip = try await Task.detached {
                    let items = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                    return try DatabaseFiles.archive(items)
                }.value
                ShareSheet.present(zip)
            } catch {
                overlay.toast("Couldn't prepare the files: \(error.localizedDescription)", icon: "exclamationmark")
            }
        }
    }

    /// The file picker is still animating away when it reports the result, and presenting
    /// anything during that is silently dropped.
    private func afterPickerCloses(_ action: @escaping @MainActor () -> Void) {
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            action()
        }
    }

}

/// Presents the system share sheet from UIKit. Wrapping UIActivityViewController in a SwiftUI
/// sheet makes it close itself straight away on iOS 26.
enum ShareSheet {
    static func present(_ url: URL) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first,
              var top = scene.keyWindow?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = top.view
        top.present(controller, animated: true)
    }
}

/// Shows what's in the file, lets you fix exercise matches, then imports.
struct ImportPreviewView: View {
    let text: String
    var onImported: (ImportCommit.Outcome) -> Void = { _ in }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(ExerciseCatalog.self) private var catalog
    @AppStorage(WeightUnit.storageKey) private var appUnit: WeightUnit = .kg

    @State private var unit: WeightUnit = .kg
    @State private var result: ImportResult?
    @State private var parseError: String?
    @State private var mapping: ImportCommit.Mapping = [:]
    @State private var duplicates: Set<Int> = []
    @State private var choosing: String?

    var body: some View {
        NavigationStack {
            Group {
                if let parseError {
                    ContentUnavailableView("Can't import this file", systemImage: "doc.questionmark", description: Text(parseError))
                } else if let result {
                    form(result)
                } else {
                    ProgressView()
                }
            }
            .inkList()
            .navigationTitle("Import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if let result, parseError == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Import \(result.workouts.count - duplicates.count)") {
                            onImported(ImportCommit.save(result, mapping: mapping, context: context, catalog: catalog))
                        }
                        .bold()
                        .disabled(result.workouts.count == duplicates.count)
                    }
                }
            }
            .sheet(item: Binding(get: { choosing.map(Choice.init) }, set: { if $0 == nil { choosing = nil } })) { choice in
                ExercisePickerView(title: "Match \"\(choice.name)\"", allowsMultiple: false) { picked in
                    if let info = picked.first { mapping[choice.name] = .some(info.id) }
                }
                .environment(\.exerciseDetailInsideEditor, true)
                .overlayHost()
            }
            .onAppear {
                unit = appUnit
                load()
            }
            .onChange(of: unit) { load() }
        }
    }

    struct Choice: Identifiable {
        let name: String
        var id: String { name }
    }

    private func load() {
        do {
            let parsed = try WorkoutImporter.parse(text, unit: unit)
            result = parsed
            parseError = nil
            duplicates = ImportCommit.duplicates(in: parsed, context: context)
            for name in parsed.exerciseNames where mapping[name] == nil {
                mapping[name] = .some(ExerciseMatcher.match(name, in: catalog.exercises))
            }
        } catch {
            parseError = error.localizedDescription
        }
    }

    private func form(_ result: ImportResult) -> some View {
        let names = result.exerciseNames
        let matched = names.filter { (mapping[$0] ?? nil) != nil }.count
        let dates = result.workouts.map(\.start)
        return Form {
            Section {
                LabeledContent("From", value: result.source.rawValue)
                LabeledContent("Workouts", value: "\(result.workouts.count)")
                if let first = dates.min(), let last = dates.max() {
                    LabeledContent("Dates", value: "\(first.formatted(date: .abbreviated, time: .omitted)) – \(last.formatted(date: .abbreviated, time: .omitted))")
                }
                if !duplicates.isEmpty {
                    LabeledContent("Already in Spotter", value: "\(duplicates.count), will be skipped")
                }
                if result.source == .strong {
                    HStack {
                        Text("Weights in the file are in")
                        Spacer()
                        SegmentedTabs(options: [(WeightUnit.kg, "kg"), (WeightUnit.lb, "lb")], selection: $unit, compact: true)
                            .frame(width: 110)
                    }
                }
            } footer: {
                if result.skippedRows > 0 {
                    Text("\(result.skippedRows) row\(result.skippedRows == 1 ? "" : "s") had no weight, reps, time or distance and will be left out.")
                }
            }

            Section {
                ForEach(names, id: \.self) { name in
                    let id = mapping[name] ?? nil
                    Button {
                        choosing = name
                    } label: {
                        HStack(spacing: 12) {
                            ExerciseThumbnail(info: id.flatMap { catalog[$0] }, size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name).foregroundStyle(.primary).lineLimit(1)
                                Text(id.map { "→ \(catalog.name($0))" } ?? "New custom exercise")
                                    .font(.caption)
                                    .foregroundStyle(id == nil ? Theme.signalText : .secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    .tint(.primary)
                    .swipeActions {
                        if id != nil {
                            Button("Keep as custom") { mapping[name] = .some(nil) }.tint(.orange)
                        }
                    }
                }
            } header: {
                Text("\(matched) of \(names.count) exercises matched")
            } footer: {
                Text("Tap one to match it to a different exercise. Unmatched ones become custom exercises you can edit later.")
            }
        }
    }
}
