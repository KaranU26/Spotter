import SwiftData
import SwiftUI

/// Front and back body diagram with each muscle shaded. Drawn in a 100 × 220 box per side,
/// in the same rounded, neutral style as the 3D figure.
struct BodyDiagram: View {
    /// Muscle slug → colour. Muscles not listed are drawn neutral.
    let colors: [String: Color]

    var body: some View {
        HStack(spacing: 18) {
            side(front: true)
            side(front: false)
        }
    }

    private func side(front: Bool) -> some View {
        VStack(spacing: 4) {
            Canvas { ctx, size in
                let s = min(size.width / 100, size.height / 220)
                let offset = CGSize(width: (size.width - 100 * s) / 2, height: (size.height - 220 * s) / 2)
                ctx.translateBy(x: offset.width, y: offset.height)
                ctx.scaleBy(x: s, y: s)
                for part in Silhouette.parts {
                    ctx.fill(part, with: .color(MuscleMapData.silhouette))
                }
                for region in front ? MuscleRegions.front : MuscleRegions.back {
                    let color = colors[region.muscle] ?? MuscleMapData.idle
                    for path in region.paths {
                        ctx.fill(path, with: .color(color))
                        ctx.stroke(path, with: .color(MuscleMapData.seam), lineWidth: 0.6)
                    }
                }
            }
            .aspectRatio(100 / 220, contentMode: .fit)
            Text(front ? "Front" : "Back").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

private func capsule(_ a: CGPoint, _ b: CGPoint, width: CGFloat) -> Path {
    let dx = b.x - a.x, dy = b.y - a.y
    let length = max(sqrt(dx * dx + dy * dy), 0.01)
    let angle = atan2(dy, dx)
    let rect = CGRect(x: -width / 2, y: -width / 2, width: length + width, height: width)
    return Path(roundedRect: rect, cornerRadius: width / 2)
        .applying(CGAffineTransform(rotationAngle: angle).concatenating(CGAffineTransform(translationX: a.x, y: a.y)))
}

private func ellipse(_ c: CGPoint, _ w: CGFloat, _ h: CGFloat, rotation: CGFloat = 0) -> Path {
    Path(ellipseIn: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        .applying(CGAffineTransform(rotationAngle: rotation).concatenating(CGAffineTransform(translationX: c.x, y: c.y)))
}

private func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
    Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
}

private func polygon(_ points: [CGPoint]) -> Path {
    var p = Path()
    p.addLines(points)
    p.closeSubpath()
    return p
}

/// Left side and its mirror across x = 50.
private func both(_ path: Path) -> [Path] {
    [path, path.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 100, ty: 0))]
}

private func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

/// The neutral body under the muscles.
enum Silhouette {
    static let parts: [Path] = {
        var parts: [Path] = [
            ellipse(p(50, 16), 21, 24),
            capsule(p(50, 24), p(50, 34), width: 11),
            rounded(29, 33, 42, 72, 16),
            rounded(32, 92, 36, 26, 12),
        ]
        parts += both(capsule(p(26, 42), p(20, 80), width: 12))
        parts += both(capsule(p(20, 82), p(16, 118), width: 10))
        parts += both(ellipse(p(15, 126), 9, 13))
        parts += both(capsule(p(40, 112), p(39, 166), width: 18))
        parts += both(capsule(p(39, 168), p(38, 206), width: 12))
        parts += both(ellipse(p(37, 212), 11, 7))
        return parts
    }()
}

/// Muscle shapes for each view, keyed by the catalog's muscle slugs.
enum MuscleRegions {
    struct Region {
        let muscle: String
        let paths: [Path]
    }

    static let front: [Region] = [
        Region(muscle: "shoulders", paths: both(ellipse(p(27, 42), 14, 12, rotation: -0.4))),
        Region(muscle: "chest", paths: both(rounded(34.5, 40, 15, 20, 7))),
        Region(muscle: "biceps", paths: both(capsule(p(23, 52), p(20, 74), width: 8))),
        Region(muscle: "forearms", paths: both(capsule(p(19, 87), p(16, 113), width: 7))),
        Region(muscle: "abdominals", paths: [rounded(42, 63, 16, 37, 6)]),
        Region(muscle: "abductors", paths: both(ellipse(p(33.5, 110), 5, 12))),
        Region(muscle: "quadriceps", paths: both(capsule(p(40, 121), p(39.5, 158), width: 13))),
        Region(muscle: "adductors", paths: both(capsule(p(47, 118), p(46, 140), width: 4.5))),
        Region(muscle: "calves", paths: both(capsule(p(36, 176), p(36, 196), width: 5))),
    ]

    static let back: [Region] = [
        Region(muscle: "traps", paths: [polygon([p(50, 27), p(65, 37), p(56, 50), p(50, 58), p(44, 50), p(35, 37)])]),
        Region(muscle: "shoulders", paths: both(ellipse(p(27, 42), 14, 12, rotation: -0.4))),
        Region(muscle: "upper_back", paths: both(polygon([p(36, 46), p(43, 50), p(49, 60), p(49, 70), p(38, 64)]))),
        Region(muscle: "lats", paths: both(polygon([p(32, 50), p(37, 66), p(48, 74), p(46, 86), p(36, 82), p(31, 64)]))),
        Region(muscle: "lower_back", paths: [rounded(43, 76, 14, 24, 5)]),
        Region(muscle: "triceps", paths: both(capsule(p(23, 50), p(20, 75), width: 8))),
        Region(muscle: "forearms", paths: both(capsule(p(19, 87), p(16, 113), width: 7))),
        Region(muscle: "glutes", paths: both(ellipse(p(42.5, 110), 15, 16))),
        Region(muscle: "hamstrings", paths: both(capsule(p(40.5, 126), p(39.5, 160), width: 12))),
        Region(muscle: "calves", paths: both(capsule(p(38.5, 172), p(38, 196), width: 10))),
    ]
}

// MARK: - Screen

/// "This week" sets or recovery per muscle, on the body diagram plus a list.
struct MuscleMapView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case sets = "Sets this week", recovery = "Recovery"
        var id: String { rawValue }
    }

    @State var mode: Mode = .sets
    @Environment(ExerciseCatalog.self) private var catalog
    @Query(filter: #Predicate<Workout> { $0.endedAt != nil }, sort: \Workout.startedAt, order: .reverse)
    private var workouts: [Workout]

    /// Weekly working sets that count as "plenty" for one muscle.
    static let weeklyTarget: Double = 12

    var body: some View {
        let entries = MuscleMapData.entries(workouts, catalog: catalog)
        let sets = MuscleLoad.sets(entries, since: .now.addingTimeInterval(-7 * 86400))
        let recovery = MuscleLoad.recovery(entries)
        ScrollView {
            VStack(spacing: 16) {
                SegmentedTabs(options: Mode.allCases.map { ($0, $0.rawValue) }, selection: $mode)

                Card {
                    BodyDiagram(colors: mode == .sets ? MuscleMapData.setColors(sets) : MuscleMapData.recoveryColors(recovery))
                        .frame(height: 300)
                        .frame(maxWidth: .infinity)
                    legend
                }

                Card {
                    ForEach(MuscleMapData.mapped, id: \.self) { muscle in
                        HStack {
                            Circle()
                                .fill(mode == .sets ? MuscleMapData.setColor(sets[muscle] ?? 0)
                                                    : MuscleMapData.recoveryColor(recovery[muscle] ?? 1))
                                .frame(width: 10, height: 10)
                            Text(Muscles.name(muscle))
                            Spacer()
                            if mode == .sets {
                                Text((sets[muscle] ?? 0).formatted(.number.precision(.fractionLength(0...1))) + " sets")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(MuscleMapData.recoveryLabel(recovery[muscle] ?? 1)).foregroundStyle(.secondary)
                            }
                        }
                        .font(.subheadline)
                    }
                }

                Text(mode == .sets
                     ? "Working sets in the last 7 days. A set counts fully for its main muscle and half for the others it works. Around \(Int(Self.weeklyTarget))+ sets a week is a solid amount for growth."
                     : "An estimate from how much you trained each muscle recently and how long ago. Treat it as a guide, not a rule.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle("Muscles")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var legend: some View {
        HStack(spacing: 14) {
            if mode == .sets {
                legendItem(MuscleMapData.setColor(0), "None")
                legendItem(MuscleMapData.setColor(4), "Some")
                legendItem(MuscleMapData.setColor(Self.weeklyTarget), "\(Int(Self.weeklyTarget))+")
            } else {
                legendItem(MuscleMapData.recoveryColor(1), "Ready")
                legendItem(MuscleMapData.recoveryColor(0.65), "Recovering")
                legendItem(MuscleMapData.recoveryColor(0.2), "Fatigued")
            }
        }
        .font(.caption)
        .frame(maxWidth: .infinity)
    }

    private func legendItem(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 14, height: 10)
            Text(text).foregroundStyle(.secondary)
        }
    }
}

/// Small version for the Profile tab.
struct MuscleMapCard: View {
    @Environment(ExerciseCatalog.self) private var catalog
    @Query(filter: #Predicate<Workout> { $0.endedAt != nil }, sort: \Workout.startedAt, order: .reverse)
    private var workouts: [Workout]

    var body: some View {
        let entries = MuscleMapData.entries(workouts, catalog: catalog)
        let sets = MuscleLoad.sets(entries, since: .now.addingTimeInterval(-7 * 86400))
        let recovery = MuscleLoad.recovery(entries)
        let fatigued = MuscleMapData.mapped.filter { (recovery[$0] ?? 1) < 0.5 }
        NavigationLink {
            MuscleMapView()
        } label: {
            Card {
                HStack {
                    Text("Muscles worked this week").font(.display(17, .bold))
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
                HStack(alignment: .center, spacing: 16) {
                    BodyDiagram(colors: MuscleMapData.setColors(sets))
                        .frame(height: 170)
                    VStack(alignment: .leading, spacing: 6) {
                        let top = sets.filter { MuscleMapData.mapped.contains($0.key) }.sorted { $0.value > $1.value }.prefix(3)
                        if top.isEmpty {
                            Text("No sets in the last 7 days.").font(.subheadline).foregroundStyle(.secondary)
                        }
                        ForEach(Array(top), id: \.key) { muscle, n in
                            HStack {
                                Text(Muscles.name(muscle)).font(.subheadline)
                                Spacer()
                                Text(n.formatted(.number.precision(.fractionLength(0...1)))).font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if !fatigued.isEmpty {
                            Label("Recovering: \(fatigued.prefix(2).map(Muscles.name).joined(separator: ", "))", systemImage: "bolt.heart")
                                .font(.caption)
                                .foregroundStyle(Theme.signalText)
                                .padding(.top, 4)
                        }
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }
}

enum MuscleMapData {
    /// Muscles that have a region on the diagram, in list order.
    static let mapped = ["chest", "shoulders", "biceps", "triceps", "forearms", "traps", "upper_back", "lats", "lower_back",
                         "abdominals", "glutes", "quadriceps", "hamstrings", "adductors", "abductors", "calves"]

    @MainActor
    static func entries(_ workouts: [Workout], catalog: ExerciseCatalog) -> [MuscleLoad.Entry] {
        let weekAgo = Date.now.addingTimeInterval(-8 * 86400)
        var entries: [MuscleLoad.Entry] = []
        for workout in workouts where workout.startedAt >= weekAgo {
            for entry in workout.exercises {
                guard let info = catalog[entry.exerciseID] else { continue }
                for set in entry.sets where set.completed && set.kind != .warmup {
                    entries.append(MuscleLoad.Entry(date: set.completedAt ?? workout.startedAt,
                                                    muscle: info.muscle, secondary: info.secondary))
                }
            }
        }
        return entries
    }

    static let silhouette = Theme.adaptive(light: 0xE4E4E7, dark: 0x333336)
    static let idle = Theme.adaptive(light: 0xCDCDD2, dark: 0x4D4D52)
    static let seam = Theme.adaptive(light: 0xFFFFFF, dark: 0x000000).opacity(0.5)

    /// Grey for untrained, then the accent getting stronger towards the weekly target.
    static func setColor(_ sets: Double) -> Color {
        guard sets > 0 else { return idle }
        let t = min(sets / MuscleMapView.weeklyTarget, 1)
        return Theme.signal.opacity(0.3 + 0.7 * t)
    }

    static func setColors(_ sets: [String: Double]) -> [String: Color] {
        sets.mapValues(setColor)
    }

    static func recoveryColor(_ recovered: Double) -> Color {
        if recovered >= 0.8 { return idle }
        // Orange (recovering) to red (fatigued).
        let t = (0.8 - recovered) / 0.8
        return Color(hue: 0.09 - 0.09 * t, saturation: 0.85, brightness: 0.95 - 0.15 * t)
    }

    static func recoveryColors(_ recovery: [String: Double]) -> [String: Color] {
        recovery.mapValues(recoveryColor)
    }

    static func recoveryLabel(_ recovered: Double) -> String {
        switch recovered {
        case 0.8...: "Ready"
        case 0.5..<0.8: "Recovering, \(Int(recovered * 100))%"
        default: "Fatigued, \(Int(recovered * 100))%"
        }
    }
}
