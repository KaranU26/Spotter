import AppKit
import Observation
import StickAuthoring
import StickKit
import SwiftUI

/// `swift run StickPreview [definitions-dir]`
///
/// Mac window for authoring exercises. It generates every Exercises/Definitions/*.json5 directly
/// (no bake step needed) and regenerates within half a second of a file being saved, keeping the
/// camera where it is, so you can edit a pose and watch the result.
@main
struct StickPreviewApp: App {
    init() {
        // Launched from the terminal there's no bundle, so ask for a normal Dock app with a window.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("Stick Preview") {
            PreviewRoot()
        }
        .defaultSize(width: 780, height: 900)
    }
}

@MainActor
@Observable
final class ExerciseLibrary {
    struct Item: Identifiable {
        var id: String
        var exercise: GeneratedExercise?
        var error: String?
    }

    let folder: URL
    private(set) var items: [Item] = []
    private(set) var reloadCount = 0
    private var signature = ""

    init() {
        if let path = CommandLine.arguments.dropFirst().first {
            folder = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            folder = RepoPaths.definitions(from: #filePath)
        }
        reloadIfChanged()
    }

    /// Cheap check: file names plus modification times. Regenerates everything when anything changed.
    func reloadIfChanged() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let current = files
            .filter { $0.pathExtension == Generator.definitionExtension }
            .map { url -> String in
                let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return "\(url.lastPathComponent)@\(date.timeIntervalSince1970)"
            }
            .sorted()
            .joined(separator: "|")
        guard current != signature else { return }
        signature = current
        items = Generator.generateAll(in: folder).map { id, result in
            switch result {
            case let .success(exercise): Item(id: id, exercise: exercise)
            case let .failure(error): Item(id: id, error: "\(error)")
            }
        }
        reloadCount += 1
    }
}

struct PreviewRoot: View {
    @State private var library = ExerciseLibrary()
    @State private var selection: String?
    @State private var outline: Double = 1.5
    @State private var speed: Double = 1
    @State private var playing = true
    @State private var spin = false

    private var item: ExerciseLibrary.Item? {
        library.items.first { $0.id == selection } ?? library.items.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Exercise", selection: Binding(get: { item?.id ?? "" }, set: { selection = $0 })) {
                ForEach(library.items) { item in
                    Text(item.error == nil ? item.id : "\(item.id) ✗").tag(item.id)
                }
            }
            .labelsHidden()

            ZStack {
                Color(white: 0.14)
                if let exercise = item?.exercise {
                    StickView(animation: exercise.animation, name: exercise.id,
                              camera: exercise.animation.camera(),
                              outlinePoints: Float(outline), idleSpin: spin ? 0.35 : 0,
                              playbackSpeed: playing ? Float(speed) : 0)
                } else if let error = item?.error {
                    Text(error).foregroundStyle(.red).padding()
                } else {
                    Text("No .json5 files in \(library.folder.path)").foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

            if let exercise = item?.exercise {
                let frames = exercise.animation.frames.count
                Text("\(exercise.definition.name) · \(exercise.animation.encoded().count) bytes · \(frames) frame\(frames == 1 ? "" : "s") · \(String(format: "%.1f", exercise.animation.duration)) s")
                    .font(.callout.monospacedDigit())
                ForEach(exercise.warnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow {
                    Text("Speed")
                    Slider(value: $speed, in: 0.1...2)
                    Text(String(format: "%.1f×", speed)).monospacedDigit()
                    Button(playing ? "Pause" : "Play") { playing.toggle() }
                        .keyboardShortcut(.space, modifiers: [])
                }
                GridRow {
                    Text("Outline")
                    Slider(value: $outline, in: 0...4)
                    Text(String(format: "%.1f pt", outline)).monospacedDigit()
                    Toggle("Idle spin", isOn: $spin)
                }
            }
            Text("Drag to orbit · scroll or pinch to zoom · space to pause · edits to \(library.folder.lastPathComponent)/*.json5 reload live")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .background(Color(white: 0.09))
        .preferredColorScheme(.dark)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                library.reloadIfChanged()
            }
        }
    }
}
