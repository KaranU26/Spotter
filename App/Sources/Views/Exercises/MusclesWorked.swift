import simd
import StickKit
import SwiftUI
import UIKit

/// "What this works", for beginners: front and back body maps with the main muscles in the accent
/// and the helpers lighter. Tapping a muscle makes it glow on the map and says what it does.
struct MusclesWorkedCard: View {
    let info: ExerciseInfo

    @State private var focused: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var main: [String] { [info.muscle].filter { MuscleMapData.mapped.contains($0) } }
    private var helpers: [String] { info.secondary.filter { MuscleMapData.mapped.contains($0) && $0 != info.muscle } }

    var body: some View {
        if main.isEmpty && helpers.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Muscles worked").font(.display(17, .bold)).foregroundStyle(Theme.chalk)
                    Spacer()
                    legend
                }

                AnatomyPair(highlight: highlight)
                    .frame(height: 300)
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(summary)

                VStack(alignment: .leading, spacing: 8) {
                    chips
                    if let focused {
                        Text(Self.role(focused, isMain: focused == info.muscle))
                            .font(.system(size: TypeScale.size(15)))
                            .foregroundStyle(Theme.chalk.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                            .transition(Motion.transition(.opacity.combined(with: .move(edge: .top)), reduceMotion: reduceMotion))
                            .id(focused)
                    } else {
                        Text("Tap a muscle to see what it does here.")
                            .font(.system(size: TypeScale.size(14)))
                            .foregroundStyle(Theme.ash)
                    }
                }
                .animation(Motion.response(reduceMotion), value: focused)
            }
            .cardSurface()
        }
    }

    /// Main muscles fully coloured, helpers lighter. A tapped muscle becomes the only main one.
    private var highlight: MuscleHighlight {
        let mainTags = Set(main.flatMap(MuscleTag.from))
        let helperTags = Set(helpers.flatMap(MuscleTag.from))
        if let focused {
            let chosen = Set(MuscleTag.from(focused))
            return MuscleHighlight(primary: chosen, secondary: mainTags.union(helperTags).subtracting(chosen))
        }
        return MuscleHighlight(primary: mainTags, secondary: helperTags)
    }

    private var legend: some View {
        HStack(spacing: 10) {
            dot(Theme.signal, "Main")
            if !helpers.isEmpty { dot(Theme.signal.opacity(0.38), "Helps") }
        }
        .font(.system(size: TypeScale.size(12), weight: .semibold))
        .foregroundStyle(Theme.ash)
    }

    private func dot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(label)
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(main + helpers, id: \.self) { muscle in
                    let isMain = main.contains(muscle)
                    let on = focused == muscle
                    Button {
                        Haptics.select()
                        focused = on ? nil : muscle
                    } label: {
                        HStack(spacing: 6) {
                            Circle().fill(isMain ? Theme.signal : Theme.signal.opacity(0.38)).frame(width: 8, height: 8)
                            Text(Muscles.name(muscle))
                        }
                        .font(.system(size: TypeScale.size(14), weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .foregroundStyle(on ? Theme.ink : Theme.chalk)
                        .background(on ? Theme.chalk : Color.clear, in: Capsule())
                        .overlay(Capsule().strokeBorder(on ? Color.clear : Theme.ash.opacity(0.45), lineWidth: 1))
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("\(Muscles.name(muscle)), \(isMain ? "main muscle" : "helper")")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .scrollClipDisabled()
    }

    private var summary: String {
        let names = main.map(Muscles.name)
        let help = helpers.map(Muscles.name)
        return "Works " + names.joined(separator: ", ") + (help.isEmpty ? "" : ", helped by " + help.joined(separator: ", "))
    }

    /// One plain sentence on the muscle's job, worded for its role in this lift.
    static func role(_ muscle: String, isMain: Bool) -> String {
        let job: String = switch muscle {
        case "chest": "Your chest pushes your arms forward and together."
        case "shoulders": "Your shoulders lift and steady your arms."
        case "biceps": "Your biceps bend your elbows and pull the weight up."
        case "triceps": "Your triceps straighten your elbows to push."
        case "forearms": "Your forearms keep your grip tight."
        case "traps": "Your traps lift and hold your shoulders back."
        case "upper_back": "Your upper back squeezes your shoulder blades together."
        case "lats": "Your lats pull your arms down and back."
        case "lower_back": "Your lower back keeps your spine straight and strong."
        case "abdominals": "Your abs brace your middle so you don't bend or twist."
        case "glutes": "Your glutes drive your hips forward and up."
        case "quadriceps": "Your quads straighten your knees."
        case "hamstrings": "Your hamstrings bend your knees and help extend your hips."
        case "adductors": "Your inner thighs pull your legs in and steady your knees."
        case "abductors": "Your outer hips push your knees out and keep you balanced."
        case "calves": "Your calves push you up onto your toes."
        default: "\(Muscles.name(muscle)) helps with this lift."
        }
        return job + (isMain ? " It does most of the work here." : " Here it helps out.")
    }
}

/// The athlete standing relaxed, seen from the front and the back, with muscles coloured.
struct AnatomyPair: View {
    let highlight: MuscleHighlight

    var body: some View {
        HStack(spacing: 4) {
            AnatomyView(back: false, highlight: highlight)
            AnatomyView(back: true, highlight: highlight)
        }
    }
}

struct AnatomyView: View {
    let back: Bool
    let highlight: MuscleHighlight

    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @State private var loaded: (key: String, image: UIImage)?
    /// False once scrolled out of a scroll view, so an off-screen chart lets go of its image.
    @State private var onScreen = true

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let dark = scheme == .dark
                let key = AnatomyRenderer.key(back: back, highlight: highlight, size: geo.size, scale: scale, dark: dark)
                Group {
                    if onScreen, let image = AnatomyRenderer.shared.cached(back: back, highlight: highlight, size: geo.size, scale: scale, dark: dark)
                        ?? (loaded?.key == key ? loaded?.image : nil) {
                        Image(uiImage: image)
                            .resizable()
                            .transition(.opacity)
                            .id(highlight.primary.map(\.rawValue).sorted())
                    } else {
                        Color.clear
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .task(id: onScreen ? key : "") {
                    guard onScreen, let image = await AnatomyRenderer.shared.image(back: back, highlight: highlight, size: geo.size,
                                                                          scale: scale, dark: dark),
                          !Task.isCancelled
                    else { return }
                    // On a highlight change a figure is already showing, so let the new one fade in with it.
                    if loaded != nil {
                        withAnimation(Motion.snappy) { loaded = (key, image) }
                    } else {
                        loaded = (key, image)
                    }
                }
                .onDisappear { loaded = nil }
            }
            .onScrollVisibilityChange(threshold: 0.01) { visible in
                onScreen = visible
                if !visible { loaded = nil }
            }
            .animation(Motion.snappy, value: highlight)
            Text(back ? "Back" : "Front").font(.system(size: TypeScale.size(12), weight: .semibold)).foregroundStyle(Theme.ash)
        }
    }
}

/// Renders and caches the front and back views of the athlete for a highlight, within a memory budget.
@MainActor
final class AnatomyRenderer {
    static let shared = AnatomyRenderer()
    private let cache = RenderedImageCache(name: "anatomy", costLimit: 16 * 1024 * 1024)

    /// Rounds each side up to a multiple of 8 points (at least 8), so layout sizes a point apart share one image.
    nonisolated static func bucket(_ size: CGSize) -> CGSize {
        func up(_ v: CGFloat) -> CGFloat { max(8, (v / 8).rounded(.up) * 8) }
        return CGSize(width: up(size.width), height: up(size.height))
    }

    static func key(back: Bool, highlight: MuscleHighlight, size: CGSize, scale: CGFloat, dark: Bool) -> String {
        let size = bucket(size)
        return [back ? "B" : "F", dark ? "D" : "L", "\(Int(size.width))x\(Int(size.height))@\(Int(scale))",
                highlight.primary.map(\.rawValue).sorted().map(String.init).joined(separator: ","),
                highlight.secondary.map(\.rawValue).sorted().map(String.init).joined(separator: ",")].joined(separator: "|")
    }

    func cached(back: Bool, highlight: MuscleHighlight, size: CGSize, scale: CGFloat, dark: Bool) -> UIImage? {
        guard size.width > 1, size.height > 1 else { return nil }
        return cache.cached(Self.key(back: back, highlight: highlight, size: size, scale: scale, dark: dark))
    }

    func image(back: Bool, highlight: MuscleHighlight, size: CGSize, scale: CGFloat, dark: Bool) async -> UIImage? {
        guard size.width > 1, size.height > 1 else { return nil }
        let size = Self.bucket(size)
        return await cache.image(Self.key(back: back, highlight: highlight, size: size, scale: scale, dark: dark)) {
            guard let renderer = StickRenderer.shared, let model = BodyModel.athlete else { return nil }
            // Card colour behind him, so the render sits on the card with only his contact shadow.
            let card: SIMD3<Float> = dark ? [0.106, 0.110, 0.122] : [0.953, 0.953, 0.957]
            let backdrop = Backdrop(top: card, bottom: card, glow: 0, line: card)
            var tint = highlight
            tint.color = dark ? [1.0, 0.78, 0.17] : [0.93, 0.29, 0.08]
            // Arms lowered from the model's A-pose to a relaxed stance, like an anatomy chart.
            var pose = model.restPose
            for (shoulder, elbow, wrist, sign) in [(Joint.shoulderL, Joint.elbowL, Joint.wristL, Float(-1)), (.shoulderR, .elbowR, .wristR, 1)] {
                let turn = simd_quatf(angle: sign * 0.42, axis: [0, 0, 1])
                let s = pose[shoulder]
                pose[elbow] = s + turn.act(pose[elbow] - s)
                pose[wrist] = s + turn.act(pose[wrist] - s)
            }
            let height = pose[.head].y + 0.14
            let aspect = Float(size.width / size.height)
            let fov: Float = 22 * .pi / 180
            // Far enough that his whole height fits, whichever is tighter: height or width.
            let fit = max(height * 1.08, 0.75 / aspect)
            let camera = OrbitCamera(target: [0, height / 2 - 0.02, 0], yaw: back ? .pi : 0, pitch: 0.04,
                                     distance: fit / 2 / tan(fov / 2), fovY: fov)
            let scene = StickScene(name: "anatomy", shapes: [], focus: camera.target, pose: pose, relaxedHands: true)
            guard let cg = try? await renderer.snapshotAsync(scene, camera: camera, width: Int(size.width * scale), height: Int(size.height * scale),
                                                             outlinePixels: Float(scale * 0.9), backdrop: backdrop, highlight: tint)
            else { return nil }
            return UIImage(cgImage: cg, scale: scale, orientation: .up)
        }
    }
}
