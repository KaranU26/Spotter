import StickKit
import SwiftUI
import UIKit

/// Renders each exercise once at list size and keeps the image, within a memory budget.
/// A 3x 48 pt thumbnail takes a couple of milliseconds on the shared Metal renderer; the GPU wait doesn't block the main thread.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = RenderedImageCache(name: "thumbnails", costLimit: 24 * 1024 * 1024)

    /// The string the cache stores an image under: file, thumbnail time, yaw, pixels and backdrop.
    func key(_ info: ExerciseInfo, points: CGFloat, scale: CGFloat, backdrop: Backdrop) -> String {
        "\(info.file)#\(info.thumbnail)#\(info.cameraYaw)@\(Int(points * scale))#\(backdrop == .studio ? "L" : "D")"
    }

    func cached(for info: ExerciseInfo, points: CGFloat, scale: CGFloat, backdrop: Backdrop = .stage) -> UIImage? {
        cache.cached(key(info, points: points, scale: scale, backdrop: backdrop))
    }

    func image(for info: ExerciseInfo, catalog: ExerciseCatalog, points: CGFloat, scale: CGFloat,
               backdrop: Backdrop = .stage) async -> UIImage? {
        await cache.image(key(info, points: points, scale: scale, backdrop: backdrop)) {
            guard let renderer = StickRenderer.shared, let animation = catalog.animation(for: info) else { return nil }
            let pixels = Int(points * scale)
            let scene = animation.scene(named: info.id, at: Double(info.thumbnail))
            guard let cg = try? await renderer.snapshotAsync(scene, camera: animation.camera(yaw: info.cameraYaw, pitch: info.cameraPitch, margin: 1.1),
                                                             width: pixels, height: pixels,
                                                             outlinePixels: Float(max(1, scale * 0.6)), backdrop: backdrop,
                                                             highlight: .none)
            else { return nil }
            return UIImage(cgImage: cg, scale: scale, orientation: .up)
        }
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
    /// The last render, tagged with the key it was made for so a size or scheme change never shows a stale one.
    @State private var loaded: (key: String, image: UIImage)?
    /// False once scrolled out of a scroll view. Eager stacks never fire `onDisappear`, so this is what lets an
    /// off-screen tile let go of its image.
    @State private var onScreen = true

    /// The cache's own render key, so editing an exercise's animation (same id, new file or angle) reloads the image.
    private var loadKey: String {
        info.map { ThumbnailCache.shared.key($0, points: size, scale: scale, backdrop: .forScheme(scheme)) } ?? ""
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius ?? size * 0.24, style: .continuous)
        let backdrop = Backdrop.forScheme(scheme)
        Group {
            if onScreen, let info, let shown = ThumbnailCache.shared.cached(for: info, points: size, scale: scale, backdrop: backdrop)
                ?? (loaded?.key == loadKey ? loaded?.image : nil) {
                Image(uiImage: shown).resizable()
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
        .task(id: onScreen ? loadKey : "") {
            guard onScreen, let info else { return }
            let key = loadKey
            // The shared render keeps running for other callers; only this tile stops waiting for it.
            guard let image = await ThumbnailCache.shared.image(for: info, catalog: catalog, points: size, scale: scale, backdrop: backdrop),
                  !Task.isCancelled
            else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { loaded = (key, image) }
        }
        // Off-screen tiles let go of their image; the bounded cache is then the only owner.
        .onDisappear { loaded = nil }
        .onScrollVisibilityChange(threshold: 0.01) { visible in
            onScreen = visible
            if !visible { loaded = nil }
        }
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
                    ExerciseAnimationView(info: info, outline: 1.5, interactive: interactive, controlAlignment: .topTrailing)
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

enum DemoPlayback {
    /// The user's choice if they made one, otherwise play unless Reduce Motion is on.
    static func isPlaying(choice: Bool?, reduceMotion: Bool) -> Bool { choice ?? !reduceMotion }
}

/// Live, rotatable 3D animation of an exercise, with a play/pause button. With Reduce Motion on it starts paused on
/// the exercise's still pose. The play/pause choice applies to this view only.
struct ExerciseAnimationView: View {
    let info: ExerciseInfo
    var outline: Float = 1.6
    var speed: Float = 1
    /// Turn slowly round the figure. Off holds the exercise's chosen angle (no plate drifting in front of the face).
    var spin = true
    /// False while something opaque (a sheet or full-screen cover) covers this view, so it stops drawing.
    var active = true
    /// Drag to rotate. Off makes the figure ignore touches (the play/pause button still works).
    var interactive = true
    var showsPlaybackControl = true
    var controlAlignment: Alignment = .bottomTrailing
    /// Lets the figure (not the button) run under the safe area.
    var extendsUnderSafeArea = false
    /// Hides the figure from VoiceOver, leaving the play/pause button reachable.
    var figureAccessibilityHidden = false

    @Environment(ExerciseCatalog.self) private var catalog

    /// One full turn every 40 seconds, so every angle of the lift comes round slowly.
    static let spin: Float = 2 * .pi / 40

    var body: some View {
        if let animation = catalog.animation(for: info) {
            // The play/pause state lives in `DemoFigure`, keyed by the exercise, so a different exercise (or one with
            // no animation in between) always starts from its own still pose and default playback.
            DemoFigure(info: info, animation: animation, outline: outline, speed: speed, spin: spin, active: active,
                       interactive: interactive, showsPlaybackControl: showsPlaybackControl,
                       controlAlignment: controlAlignment, extendsUnderSafeArea: extendsUnderSafeArea,
                       figureAccessibilityHidden: figureAccessibilityHidden)
                .id(info.id)
        } else {
            ZStack {
                LinearGradient(colors: [Theme.stageTop, Theme.stageFloor], startPoint: .top, endPoint: .bottom)
                Label(info.isCustom ? "No animation" : "Animation unavailable", systemImage: info.isCustom ? "figure.stand" : "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The figure and its play/pause button; owns the user's choice for one exercise.
private struct DemoFigure: View {
    let info: ExerciseInfo
    let animation: StickAnimation
    let outline: Float
    let speed: Float
    let spin: Bool
    let active: Bool
    let interactive: Bool
    let showsPlaybackControl: Bool
    let controlAlignment: Alignment
    let extendsUnderSafeArea: Bool
    let figureAccessibilityHidden: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// False once scrolled out of a scroll view, so the 3D view stops drawing. Stays true outside scroll views.
    @State private var onScreen = true
    /// The user's play/pause choice; nil until they make one.
    @State private var choice: Bool?

    var body: some View {
        let playing = DemoPlayback.isPlaying(choice: choice, reduceMotion: reduceMotion)
        ZStack(alignment: controlAlignment) {
            StickView(animation: animation, name: info.id, camera: animation.camera(yaw: info.cameraYaw, pitch: info.cameraPitch),
                      outlinePoints: outline, idleSpin: playing && spin && !reduceMotion ? ExerciseAnimationView.spin : 0,
                      playbackSpeed: playing ? speed : 0, backdrop: .forScheme(scheme),
                      highlight: .none, isActive: active && onScreen && scenePhase == .active,
                      startTime: Double(info.thumbnail))
                .ignoresSafeArea(edges: extendsUnderSafeArea ? .all : [])
                .allowsHitTesting(interactive)
                .accessibilityHidden(figureAccessibilityHidden)
                .onScrollVisibilityChange(threshold: 0.05) { onScreen = $0 }
            if showsPlaybackControl {
                playbackButton(playing: playing).padding(10)
            }
        }
    }

    private func playbackButton(playing: Bool) -> some View {
        Button {
            Haptics.select()
            choice = !playing
        } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.chalk)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                // Drawn 34 pt; the tappable area around it is 44 pt.
                .frame(width: 34, height: 34)
                .glassEffect(.regular.interactive(), in: .circle)
                .minimumHitTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playing ? "Pause demo" : "Play demo")
    }
}
