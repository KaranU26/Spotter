import Foundation
import StickAuthoring
import StickKit

// `swift run stick-bake [definitions-dir] [output-dir]`
// Turns every Exercises/Definitions/*.json5 into Exercises/Baked/<id>.stk plus catalog.json.
// Exits non-zero if any definition fails; warnings are printed but don't stop the bake.

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.contains(where: { $0.hasPrefix("-") }) {
    print("usage: stick-bake [definitions-dir] [output-dir]\n  defaults: Exercises/Definitions → Exercises/Baked")
    exit(arguments.contains { $0 == "-h" || $0 == "--help" } ? 0 : 2)
}
let definitions = arguments.count > 0 ? URL(fileURLWithPath: arguments[0], isDirectory: true) : RepoPaths.definitions(from: #filePath)
let output = arguments.count > 1 ? URL(fileURLWithPath: arguments[1], isDirectory: true) : RepoPaths.baked(from: #filePath)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

var catalog: [CatalogEntry] = []
var failures = 0
var warningCount = 0

for (id, result) in Generator.generateAll(in: definitions) {
    switch result {
    case let .failure(error):
        failures += 1
        print("✗ \(id): \(error)")
    case let .success(exercise):
        if let base = exercise.reusedFrom {
            // Variant: shares the base exercise's file, costs nothing extra.
            catalog.append(CatalogEntry(exercise, file: "\(base).\(StickAnimation.fileExtension)", bytes: 0))
            print("✓ \(id)  → \(base).stk (variant)")
            continue
        }
        let data = exercise.animation.encoded()
        let file = "\(id).\(StickAnimation.fileExtension)"
        try data.write(to: output.appendingPathComponent(file))
        catalog.append(CatalogEntry(exercise, file: file, bytes: data.count))
        let frames = exercise.animation.frames.count
        print("✓ \(id).stk  \(data.count) bytes  (\(frames) frame\(frames == 1 ? "" : "s"), \(exercise.animation.props.count) props)")
        for warning in exercise.warnings {
            warningCount += 1
            print("    ⚠︎ \(warning)")
        }
    }
}

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
try encoder.encode(catalog).write(to: output.appendingPathComponent("catalog.json"))

let total = catalog.reduce(0) { $0 + $1.bytes }
print("\(catalog.count) baked, \(failures) failed, \(warningCount) warnings · \(total) bytes total → \(output.standardizedFileURL.path)")
if failures > 0 { exit(1) }
