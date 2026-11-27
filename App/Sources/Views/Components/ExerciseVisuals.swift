import StickKit
import SwiftUI
import UIKit

/// Renders each exercise once at list size and keeps the image.
/// A 3x 48 pt thumbnail takes a couple of milliseconds on the shared Metal renderer.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private var images: [String: UIImage] = [:]

    func image(for info: ExerciseInfo, catalog: ExerciseCatalog, points: CGFloat, scale: CGFloat,
               backdrop: Backdrop = .stage) -> UIImage? {
        let key = "\(info.file)#\(info.thumbnail)#\(info.cameraYaw)@\(Int(points * scale))#\(backdrop == .studio ? "L" : "D")"

        if let cached = images[key] { return cached }
        guard let renderer = StickRenderer.shared, let animation = catalog.animation(for: info) else { return nil }
        let pixels = Int(points * scale)
        let scene = animation.scene(named: info.id, at: Double(info.thumbnail))
        guard let cg = try? renderer.snapshot(scene, camera: animation.camera(yaw: info.cameraYaw, pitch: info.cameraPitch, margin: 1.1),
                                              width: pixels, height: pixels,
                                              outlinePixels: Float(max(1, scale * 0.6)), backdrop: backdrop,
                                              highlight: .none)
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
    /// Defaults to a quarter of the size, which suits small list thumbnails.
    var cornerRadius: CGFloat?

    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius ?? size * 0.24, style: .continuous)
        Group {
            if let info, let image = ThumbnailCache.shared.image(for: info, catalog: catalog, points: size, scale: scale,
                                                                 backdrop: .forScheme(scheme)) {
                Image(uiImage: image).resizable()
            } else {
                shape.fill(LinearGradient(colors: [Theme.stageTop, Theme.stageFloor], startPoint: .top, endPoint: .bottom))
                    .overlay(Image(systemName: "figure.strengthtraining.traditional")
                        .font(.system(size: TypeScale.size(size * 0.4)))
                        .foregroundStyle(Theme.ash))
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.rule.opacity(0.6)))
    }
}

extension ExerciseInfo {
    /// The muscles this exercise works, coloured on its figure: main ones fully, helpers lightly.
    var highlight: MuscleHighlight {
        MuscleHighlight(primary: Set(MuscleTag.from(muscle)), secondary: Set(secondary.flatMap(MuscleTag.from)))
    }
}

extension Backdrop {
    static func forScheme(_ scheme: ColorScheme) -> Backdrop { scheme == .dark ? .stage : .studio }
}

/// The spotlit panel where an exercise's figure performs, with content set below it on the same surface.
struct Stage<Content: View>: View {
    let info: ExerciseInfo?
    var height: CGFloat = 250
    var interactive = false
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.stage, style: .continuous)
        // The content panel rides up over the bottom of the figure on a rounded top edge,
        // like a sheet over a photo.
        VStack(alignment: .leading, spacing: -26) {
            Group {
                if let info {
                    ExerciseAnimationView(info: info, outline: 1.5)
                        .allowsHitTesting(interactive)
                } else {
                    LinearGradient(colors: [Theme.stageTop, Theme.stageFloor], startPoint: .top, endPoint: .bottom)
                }
            }
            .frame(height: height + 26)
            content
                .padding(.top, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.stagePanel,
                            in: UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous))
        }
        .background(Theme.stagePanel)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.rule.opacity(0.6)))
    }
}

/// Live, rotatable 3D animation of an exercise.
struct ExerciseAnimationView: View {
    let info: ExerciseInfo
    var outline: Float = 1.6
    var speed: Float = 1
    /// Turn slowly round the figure. Off holds the exercise's chosen angle (no plate drifting in front of the face).
    var spin = true

    @Environment(ExerciseCatalog.self) private var catalog
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// One full turn every 40 seconds, so every angle of the lift comes round slowly.
    static let spin: Float = 2 * .pi / 40

    var body: some View {
        if let animation = catalog.animation(for: info) {
            StickView(animation: animation, name: info.id, camera: animation.camera(yaw: info.cameraYaw, pitch: info.cameraPitch),
                      outlinePoints: outline, idleSpin: reduceMotion || !spin ? 0 : Self.spin, playbackSpeed: speed, backdrop: .forScheme(scheme),
                      highlight: .none)
        } else {
            ZStack {
                LinearGradient(colors: [Theme.stageTop, Theme.stageFloor], startPoint: .top, endPoint: .bottom)
                Label(info.isCustom ? "No animation" : "Animation unavailable", systemImage: info.isCustom ? "figure.stand" : "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
        }
    }
}
