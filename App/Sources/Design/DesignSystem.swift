import SwiftUI
import UIKit

// Two looks share one set of tokens. "Studio" (light): white pages, pale grey cards,
// near-black hero cards and buttons, one orange-red accent. "Stage" (dark): true black, chalk
// controls, plate yellow. Every token resolves per colour scheme, so a view can flip a panel by
// setting `.environment(\.colorScheme, .dark)`. The app follows the system appearance unless the user picks one.
// See App/DESIGN.md.

/// A colour as light and dark hex values, so tests can check contrast without resolving a `Color`.
nonisolated struct HexPair: Sendable {
    let light: UInt32
    let dark: UInt32
}

/// The hex values behind `Theme`'s colours that carry text or sit under it.
nonisolated enum Palette {
    static let ink = HexPair(light: 0xFFFFFF, dark: 0x000000)
    static let iron = HexPair(light: 0xF3F3F4, dark: 0x1B1C1F)
    static let steel = HexPair(light: 0xE6E6E9, dark: 0x2A2C31)
    static let chalk = HexPair(light: 0x111113, dark: 0xF4F2ED)
    static let ash = HexPair(light: 0x66666B, dark: 0x9A9DA4)
    static let signal = HexPair(light: 0xEE4B14, dark: 0xFFC72C)
    static let signalText = HexPair(light: 0xB2330A, dark: 0xFFC72C)
    static let positiveText = HexPair(light: 0x166C3D, dark: 0x2BB673)
    static let hero = HexPair(light: 0x1E1E20, dark: 0x1B1C1F)
    static let raised = HexPair(light: 0xFFFFFF, dark: 0x1B1C1F)
    static let stagePanel = HexPair(light: 0xF3F3F4, dark: 0x0D0E0F)
}

enum Theme {
    /// Page background.
    static let ink = adaptive(Palette.ink)
    /// Cards and list rows.
    static let iron = adaptive(Palette.iron)
    /// Fields, chips, unticked checks, secondary buttons.
    static let steel = adaptive(Palette.steel)
    /// Primary text, primary buttons, ticked sets.
    static let chalk = adaptive(Palette.chalk)
    /// Secondary text. At least 4.5:1 on ink, iron and steel in both modes.
    static let ash = adaptive(Palette.ash)
    /// Hairlines that carry structure (table rules), nothing else.
    static let rule = Color(uiColor: Dynamic.color { $0 ? UIColor(white: 1, alpha: 0.08) : UIColor(white: 0, alpha: 0.08) })
    /// The one accent: live and earned states (timers, rest ring, records, streak, this week).
    static let signal = adaptive(Palette.signal)
    /// `signal` for small text: the light orange is only 3.7:1 on white, so text uses a deeper shade
    /// (5.0:1 on steel, the darkest light surface). Fills, rings, dots and big numbers keep `signal`.
    static let signalText = adaptive(Palette.signalText)
    /// Improvements (+% volume, a better measurement), as text (5.19:1 on steel in light mode).
    static let positiveText = adaptive(Palette.positiveText)
    /// Near-black feature cards (weekly progress) in light mode; plain cards in dark.
    static let hero = adaptive(Palette.hero)
    /// Sheets and the keypad sit on this.
    static let raised = adaptive(Palette.raised)
    /// Dims the page behind a sheet.
    static let scrim = Color(uiColor: Dynamic.color { $0 ? UIColor(white: 0, alpha: 0.6) : UIColor(white: 0, alpha: 0.32) })

    /// The ends of the 3D figure's backdrop (StickKit's Backdrop .studio / .stage), so panels around it blend in.
    static let stageTop = adaptiveRGB(light: (0.900, 0.902, 0.910), dark: (0.105, 0.110, 0.122))
    static let stageFloor = adaptiveRGB(light: (0.800, 0.804, 0.815), dark: (0.050, 0.053, 0.060))
    /// What the content under a figure sits on.
    static let stagePanel = adaptive(Palette.stagePanel)

    /// Calibrated plate colours, used as a data code: supersets, set types.
    enum Plate {
        static let red = Color(hex: 0xE5403A)
        static let blue = Color(hex: 0x3A78F2)
        static let yellow = Color(hex: 0xF2B705)
        static let green = Color(hex: 0x2BB673)
    }

    // Older names, kept so every screen picks up the palette.
    static let accent = signal
    static let gold = signal
    static let card = iron
    static let background = ink

    enum Radius {
        static let stage: CGFloat = 28
        static let card: CGFloat = 22
        static let field: CGFloat = 12
    }

    nonisolated static func adaptive(_ pair: HexPair) -> Color {
        adaptive(light: pair.light, dark: pair.dark)
    }

    nonisolated static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: Dynamic.color { $0 ? UIColor(hex: dark) : UIColor(hex: light) })
    }

    nonisolated private static func adaptiveRGB(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(uiColor: Dynamic.color {
            let c = $0 ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
}

/// UIKit resolves dynamic colours on SwiftUI's render threads, so the provider must not be
/// main-actor isolated (the project default), or the isolation check traps.
nonisolated enum Dynamic {
    /// `provider` gets `true` for dark mode.
    static func color(_ provider: @escaping @Sendable (Bool) -> UIColor) -> UIColor {
        UIColor { traits in provider(traits.userInterfaceStyle == .dark) }
    }
}

/// Light, dark, or follow the system. Stored in UserDefaults under `key`.
enum AppearanceMode: String, CaseIterable {
    case light, dark, system
    static let key = "appearance"
    /// Follow the system until the user picks Light or Dark.
    static let defaultValue: AppearanceMode = .system

    var scheme: ColorScheme? {
        switch self {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }

    var title: String {
        switch self {
        case .light: "Light"
        case .dark: "Dark"
        case .system: "Auto"
        }
    }
}

nonisolated extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: Type

extension Font {
    /// SF Pro Expanded, for titles, routine names and big numbers. Scales with Dynamic Type.
    static func display(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: TypeScale.size(size), weight: weight).width(.expanded)
    }

    /// Expanded numerals that don't jump around as they change. Scales with Dynamic Type.
    static func number(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: TypeScale.size(size), weight: weight).width(.expanded).monospacedDigit()
    }
}

/// The design is drawn at fixed point sizes (the default text size). `size(_:)` scales one for the reader's
/// Dynamic Type setting, following the curve of the nearest system text style: a 15 pt label grows like
/// Subheadline, a 34 pt title like Large Title. Big display numbers are capped so they don't swamp the
/// screen at accessibility sizes; body text can reach twice its size.
///
/// SwiftUI only scales fonts built from text styles, so RootView keeps `category` current and rebuilds its
/// content when the setting changes.
enum TypeScale {
    static var category: UIContentSizeCategory = .large {
        didSet { if category != oldValue { cache.removeAll() } }
    }
    private static var cache: [CGFloat: CGFloat] = [:]

    static func size(_ size: CGFloat) -> CGFloat {
        if category == .large { return size }
        if let hit = cache[size] { return hit }
        let style: UIFont.TextStyle = switch size {
        case 34...: .largeTitle
        case 28..<34: .title1
        case 22..<28: .title2
        case 20..<22: .title3
        case 17..<20: .body
        case 16..<17: .callout
        case 15..<16: .subheadline
        case 13..<15: .footnote
        case 12..<13: .caption1
        default: .caption2
        }
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        let scaled = UIFontMetrics(forTextStyle: style).scaledValue(for: size, compatibleWith: traits)
        let cap: CGFloat = size >= 40 ? 1.3 : size >= 28 ? 1.6 : 2.0
        let result = min(scaled, size * cap)
        cache[size] = result
        return result
    }
}

enum Appearance {
    /// Navigation titles in the display face, app-wide.
    @MainActor
    static func apply() {
        let large = UIFont.systemFont(ofSize: TypeScale.size(32), weight: .heavy, width: .expanded)
        let inline = UIFont.systemFont(ofSize: TypeScale.size(17), weight: .bold, width: .expanded)
        let chalk = Dynamic.color { $0 ? UIColor(hex: 0xF4F2ED) : UIColor(hex: 0x111113) }
        let bar = UINavigationBar.appearance()
        bar.largeTitleTextAttributes = [.font: large, .foregroundColor: chalk, .kern: -0.4]
        bar.titleTextAttributes = [.font: inline, .foregroundColor: chalk]
    }
}

// MARK: Motion

enum Motion {
    /// The one response curve: quick, slightly springy.
    static let snappy = Animation.snappy(duration: 0.28, extraBounce: 0.04)

    /// `snappy`, or a short fade when Reduce Motion is on.
    static func response(_ reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.15) : snappy
    }

    /// `transition`, or a plain fade when Reduce Motion is on.
    static func transition(_ transition: AnyTransition, reduceMotion: Bool) -> AnyTransition { reduceMotion ? .opacity : transition }
}

// MARK: Buttons

/// Chalk pill with ink text: the main action on a screen.
struct PrimaryButtonStyle: ButtonStyle {
    var large = false
    var fill: Color = Theme.chalk
    var text: Color = Theme.ink
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(large ? .display(17, .bold) : .system(size: TypeScale.size(15), weight: .semibold))
            .foregroundStyle(text)
            .frame(maxWidth: .infinity)
            .padding(.vertical, large ? 16 : 12)
            .padding(.horizontal, 18)
            .background(fill.opacity(isEnabled ? 1 : 0.35), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, down in if down { Haptics.press() } }
    }
}

/// Steel pill with chalk text.
struct SecondaryButtonStyle: ButtonStyle {
    var fill = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: TypeScale.size(15), weight: .semibold))
            .foregroundStyle(Theme.chalk)
            .frame(maxWidth: fill ? .infinity : nil)
            .padding(.vertical, 12)
            .padding(.horizontal, 18)
            .background(Theme.steel.opacity(configuration.isPressed ? 0.7 : 1), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, down in if down { Haptics.press() } }
    }
}

/// Any tappable surface: dips slightly while pressed.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, down in if down { Haptics.press() } }
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
    static var primaryLarge: PrimaryButtonStyle { PrimaryButtonStyle(large: true) }
}

extension ButtonStyle where Self == SecondaryButtonStyle {
    static var secondary: SecondaryButtonStyle { SecondaryButtonStyle() }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

// MARK: Touch targets

extension View {
    /// Pads a control's tappable area to Apple's 44 pt minimum without changing how it looks: the extra
    /// space is transparent. `width: false` grows only the height, for controls packed side by side in a row.
    func minimumHitTarget(width: Bool = true) -> some View {
        frame(minWidth: width ? 44 : nil, minHeight: 44).contentShape(Rectangle())
    }
}

// MARK: Surfaces

extension View {
    /// Iron card with the card radius.
    func cardSurface(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.iron, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    /// Lists on the ink background with iron rows.
    func inkList() -> some View {
        self.scrollContentBackground(.hidden)
            .background(Theme.ink)
    }
}

/// Section heading in the display face, with an optional trailing view.
struct SectionHeading<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.display(20, .bold)).foregroundStyle(Theme.chalk)
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension SectionHeading where Trailing == EmptyView {
    init(_ title: String) {
        self.title = title
        self.trailing = EmptyView()
    }
}

/// Capsule filter chip. Selected chips are chalk.
struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: TypeScale.size(14), weight: .semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .foregroundStyle(selected ? Theme.ink : Theme.chalk)
                .background(selected ? Theme.chalk : Color.clear, in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? Color.clear : Theme.ash.opacity(0.45), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .animation(Motion.snappy, value: selected)
    }
}
