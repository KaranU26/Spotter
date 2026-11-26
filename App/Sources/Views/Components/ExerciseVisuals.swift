import StickKit
import SwiftUI
import UIKit

/// Renders each exercise once at list size and keeps the image.
/// A 3x 48 pt thumbnail takes a couple of milliseconds on the shared Metal renderer.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private var images: [String: UIImage] = [:]

    func image(for info: ExerciseInfo, catalog: ExerciseCatalog, points: CGFloat, scale: CGFloat) -> UIImage? {
        let key = "\(info.file)#\(info.thumbnail)#\(info.cameraYaw)@\(Int(points * scale))"
        if let cached = images[key] { return cached }
        guard let renderer = StickRenderer.shared, let animation = catalog.animation(for: info) else { return nil }
        let pixels = Int(points * scale)
        let scene = animation.scene(named: info.id, at: Double(info.thumbnail))
        guard let cg = try? renderer.snapshot(scene, camera: animation.camera(yaw: info.cameraYaw, pitch: info.cameraPitch, margin: 1.1),
                                              width: pixels, height: pixels,
                                              outlinePixels: Float(max(1, scale * 0.6)))
        else { return nil }
        let image = UIImage(cgImage: cg, scale: scale, orientation: .up)
        images[key] = image
        return image
    }
}

/// Small rounded 3D still of an exercise, for lists.
struct ExerciseThumbnail: View {
    let info: ExerciseInfo?
    var size: CGFloat = 48

    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        Group {
            if let info, let image = ThumbnailCache.shared.image(for: info, catalog: catalog, points: size, scale: scale) {
                Image(uiImage: image).resizable()
            } else {
                shape.fill(Color(white: 0.18))
                    .overlay(Image(systemName: "figure.strengthtraining.traditional").foregroundStyle(.secondary))
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.06)))
    }
}

/// Live, rotatable 3D animation of an exercise.
struct ExerciseAnimationView: View {
    let info: ExerciseInfo
    var outline: Float = 1.6
    var speed: Float = 1

    @Environment(ExerciseCatalog.self) private var catalog

    var body: some View {
        if let animation = catalog.animation(for: info) {
            StickView(animation: animation, name: info.id, camera: animation.camera(yaw: info.cameraYaw, pitch: info.cameraPitch),
                      outlinePoints: outline, idleSpin: 0, playbackSpeed: speed)
        } else {
            ZStack {
                Color(white: 0.15)
                Label(info.isCustom ? "No animation" : "Animation unavailable", systemImage: info.isCustom ? "figure.stand" : "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
        }
    }
}
