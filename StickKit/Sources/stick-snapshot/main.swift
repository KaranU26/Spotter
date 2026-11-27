import CoreGraphics
import Foundation
import ImageIO
import StickAuthoring
import StickKit
import UniformTypeIdentifiers

// `swift run stick-snapshot [output-dir] [--baked dir] [--frames]`
//
// Writes contact-sheet.png: one row per baked exercise (default Exercises/Baked/*.stk), six moments of the
// rep from a three-quarter view plus one side view. With --frames, also writes every frame of one loop
// at 30 fps per exercise (three-quarter and side), for turning into video with ffmpeg.

var arguments = Array(CommandLine.arguments.dropFirst())
if arguments.contains(where: { $0.hasPrefix("-") && !["--frames", "--baked", "--only", "--cell", "--light", "--highlight", "--hands", "--hips", "--torso", "--head"].contains($0) }) {
    print("usage: stick-snapshot [output-dir] [--baked dir] [--only id1,id2] [--cell px] [--frames]")
    exit(arguments.contains { $0 == "-h" || $0 == "--help" } ? 0 : 2)
}
let wantFrames = arguments.contains("--frames")
let backdrop: Backdrop = arguments.contains("--light") ? .studio : .stage
arguments.removeAll { $0 == "--light" }
let wantHighlight = arguments.contains("--highlight")
// --hands: every column zooms on the left hand, to check grips.
let wantHands = arguments.contains("--hands")
// --hips: every column zooms on the hips, to check the shorts.
let wantHips = arguments.contains("--hips")
let wantTorso = arguments.contains("--torso")
// --head: every column circles the head close up, to check the hair and face.
let wantHead = arguments.contains("--head")
arguments.removeAll { $0 == "--head" }
arguments.removeAll { $0 == "--torso" }
arguments.removeAll { $0 == "--hips" }
arguments.removeAll { $0 == "--hands" }
arguments.removeAll { $0 == "--highlight" }
arguments.removeAll { $0 == "--frames" }
var cellArgument: Int?
// --only id1,id2 renders just those exercises.
var only: Set<String>?
if let i = arguments.firstIndex(of: "--only"), i + 1 < arguments.count {
    only = Set(arguments[i + 1].split(separator: ",").map(String.init))
    arguments.removeSubrange(i...(i + 1))
}
var baked = RepoPaths.baked(from: #filePath)
if let i = arguments.firstIndex(of: "--baked"), i + 1 < arguments.count {
    baked = URL(fileURLWithPath: arguments[i + 1], isDirectory: true)
    arguments.removeSubrange(i...(i + 1))
}
let output = URL(fileURLWithPath: arguments.first ?? RepoPaths.root(from: #filePath).appendingPathComponent("snapshots").path,
                 isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func write(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

let renderer = try StickRenderer()
if let i = arguments.firstIndex(of: "--cell"), i + 1 < arguments.count {
    cellArgument = Int(arguments[i + 1])
    arguments.removeSubrange(i...(i + 1))
}
// Per-exercise starting camera from catalog.json, when the baked folder has one.
let views: [String: (yaw: Float, pitch: Float)] = {
    guard let data = try? Data(contentsOf: baked.appendingPathComponent("catalog.json")),
          let entries = try? JSONDecoder().decode([CatalogEntry].self, from: data) else { return [:] }
    return Dictionary(uniqueKeysWithValues: entries.map { ($0.id, ($0.cameraYaw, $0.cameraPitch)) })
}()

// The muscles each exercise works, for --highlight.
let highlights: [String: MuscleHighlight] = {
    guard wantHighlight, let data = try? Data(contentsOf: baked.appendingPathComponent("catalog.json")),
          let entries = try? JSONDecoder().decode([CatalogEntry].self, from: data) else { return [:] }
    return Dictionary(uniqueKeysWithValues: entries.map {
        ($0.id, MuscleHighlight(primary: Set(MuscleTag.from($0.muscle)), secondary: Set($0.secondary.flatMap(MuscleTag.from))))
    })
}()

let files = ((try? FileManager.default.contentsOfDirectory(at: baked, includingPropertiesForKeys: nil)) ?? [])
    .filter { $0.pathExtension == StickAnimation.fileExtension }
    .filter { only == nil || only!.contains($0.deletingPathExtension().lastPathComponent) }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }
guard !files.isEmpty else {
    print("No .stk files in \(baked.path). Run `swift run stick-bake` first.")
    exit(1)
}

let cell = cellArgument ?? 300
let moments = 6
let columns = moments + 1
let start = Date()
guard let sheet = CGContext(data: nil, width: cell * columns, height: cell * files.count, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
else { throw CocoaError(.fileWriteUnknown) }

for (row, file) in files.enumerated() {
    let name = file.deletingPathExtension().lastPathComponent
    let animation = try StickAnimation(contentsOf: file)
    let view = views[name] ?? (0.7, 0.2)
    let threeQuarter = animation.camera(yaw: view.yaw, pitch: view.pitch)
    let side = animation.camera(yaw: 1.35, pitch: 0.12)
    let y = cell * (files.count - 1 - row)   // CoreGraphics counts rows from the bottom

    for column in 0..<columns {
        let isSide = column == moments
        let time = isSide ? 0 : Double(animation.duration) * Double(column) / Double(moments)
        let frameScene = animation.scene(named: name, at: time)
        var camera = isSide ? side : threeQuarter
        if wantHead {
            camera.target = frameScene.pose?[.head] ?? camera.target
            camera.distance = 0.6
            camera.yaw = view.yaw + Float(column) * 0.9
        } else if wantTorso {
            // Shoulders and back close up, circling the figure: for checking shrugs, rows and curls.
            camera.target = frameScene.pose?[.chest] ?? camera.target
            camera.distance = 1.25
            camera.yaw = view.yaw + Float(column) * 0.9
        } else if wantHips {
            camera.target = frameScene.pose?[.pelvis] ?? camera.target
            camera.distance = 1.3
            camera.yaw = view.yaw + Float(column) * 0.9
        } else if wantHands {
            camera.target = frameScene.pose?[.wristL] ?? camera.target
            camera.distance = 0.75
            camera.yaw = view.yaw + (isSide ? 1.4 : Float(column) * 0.5 - 1.2)
        }
        let image = try renderer.snapshot(frameScene, camera: camera,
                                          width: cell, height: cell, outlinePixels: 2, backdrop: backdrop, highlight: highlights[name] ?? .none)
        sheet.draw(image, in: CGRect(x: cell * column, y: y, width: cell, height: cell))
    }
    print("row \(row + 1): \(name)")

    if wantFrames {
        let folder = output.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let frameCount = Int((animation.duration * 30).rounded())
        for (label, camera) in [("three-quarter", threeQuarter), ("side", side)] {
            for i in 0..<frameCount {
                let image = try renderer.snapshot(animation.scene(named: name, at: Double(i) / 30), camera: camera,
                                                  width: 480, height: 480, outlinePixels: 2.5, backdrop: backdrop, highlight: highlights[name] ?? .none)
                try write(image, to: folder.appendingPathComponent("\(label)-\(String(format: "%03d", i)).png"))
            }
        }
    }
}

try write(sheet.makeImage()!, to: output.appendingPathComponent("contact-sheet.png"))
print("contact-sheet.png: \(files.count) exercises in \(String(format: "%.2f", Date().timeIntervalSince(start))) s → \(output.path)")
