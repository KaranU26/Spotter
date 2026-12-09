import SwiftUI
import UIKit

// In-app menus, pickers, confirmations and toasts. They replace UIKit's menus and alerts so every
// choice in the app looks like the app. Each presentation level (the root, the logger, each sheet)
// installs a host with `.overlayHost()`; anything inside it calls `@Environment(\.overlay)`.

@MainActor
@Observable
final class OverlayCenter {
    struct Presented: Identifiable {
        let id = UUID()
        let content: AnyView
    }

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let text: String
        let icon: String
        var actionTitle: String?
        var action: (() -> Void)?

        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }

    fileprivate(set) var sheet: Presented?
    fileprivate(set) var toast: Toast?
    fileprivate let hosted: Bool
    private var toastTask: Task<Void, Never>?

    init(hosted: Bool = true) {
        self.hosted = hosted
    }

    /// Placeholder for views outside any host; presenting on it does nothing.
    static let unhosted = OverlayCenter(hosted: false)

    /// Shows any content in the bottom card.
    func present<Content: View>(@ViewBuilder _ content: () -> Content) {
        guard hosted else {
            assertionFailure("Presented an overlay with no .overlayHost() above it")
            return
        }
        Haptics.tap()
        withAnimation(Motion.sheet) { sheet = Presented(content: AnyView(content())) }
    }

    func dismiss() {
        withAnimation(Motion.sheet) { sheet = nil }
    }

    /// Runs the toast's action (Undo) and hides it.
    func runToastAction() {
        let action = toast?.action
        toastTask?.cancel()
        withAnimation(Motion.sheet) { toast = nil }
        Haptics.select()
        action?()
    }

    /// Runs `action` once the card has (logically) closed, so anything it presents isn't fighting it.
    func dismiss(then action: @escaping () -> Void) {
        withAnimation(Motion.sheet, completionCriteria: .logicallyComplete) {
            sheet = nil
        } completion: {
            action()
        }
    }

    /// A menu of actions in grouped sections, with optional submenus.
    func menu(_ title: String? = nil, subtitle: String? = nil, _ sections: [[MenuItem]]) {
        present { ActionMenu(title: title, subtitle: subtitle, sections: sections) }
    }

    /// Choose one of a list of options.
    func choose<Value: Hashable>(_ title: String, subtitle: String? = nil, options: [Choice<Value>], selected: Value?,
                                 layout: ChoiceLayout = .list, onSelect: @escaping (Value) -> Void) {
        present {
            ChoiceSheet(title: title, subtitle: subtitle, options: options, selected: selected, layout: layout, onSelect: onSelect)
        }
    }

    /// Asks before doing something. `destructive` paints the confirm button red.
    func confirm(_ title: String, message: String? = nil, confirm: String, destructive: Bool = false,
                 cancel: String = "Cancel", onCancel: (() -> Void)? = nil, action: @escaping () -> Void) {
        present {
            ConfirmSheet(title: title, message: message, confirmTitle: confirm, destructive: destructive,
                         cancelTitle: cancel, onCancel: onCancel, action: action)
        }
    }

    /// Asks for a line of text.
    func prompt(_ title: String, placeholder: String, initial: String = "", confirm: String = "Save",
                action: @escaping (String) -> Void) {
        present { PromptSheet(title: title, placeholder: placeholder, initial: initial, confirmTitle: confirm, action: action) }
    }

    /// A short note at the top of the screen that goes away by itself.
    func toast(_ text: String, icon: String = "checkmark", actionTitle: String? = nil, silent: Bool = false,
               action: (() -> Void)? = nil) {
        guard hosted else { return }
        if !silent { if action == nil { Haptics.success() } else { Haptics.tap() } }
        toastTask?.cancel()
        withAnimation(Motion.sheet) { toast = Toast(text: text, icon: icon, actionTitle: actionTitle, action: action) }
        let assisted = UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
        if UIAccessibility.isVoiceOverRunning {
            let hint = actionTitle.map { ". \($0) is in the actions menu." } ?? ""
            AccessibilityNotification.Announcement(text + hint).post()
        }
        // An Undo stays until it's used or replaced for VoiceOver and Switch Control users, who need longer
        // than a few seconds to reach it (WCAG 2.2.1).
        if assisted, action != nil { return }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(action == nil ? (assisted ? 5 : 2.4) : 4.5))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.sheet) { self.toast = nil }
        }
    }
}

extension EnvironmentValues {
    @Entry var overlay: OverlayCenter = .unhosted
    /// Height of the screen area overlays sit in (inside the safe area); 0 until measured.
    @Entry var overlaySpace: CGFloat = 0
}


extension Motion {
    /// Sheets and toasts: a touch softer than `snappy`.
    static let sheet = Animation.spring(response: 0.38, dampingFraction: 0.86)
}

// MARK: Host

extension View {
    /// Lets everything inside present in-app menus, pickers, confirmations and toasts.
    func overlayHost() -> some View {
        modifier(OverlayHost())
    }
}

private struct OverlayHost: ViewModifier {
    @State private var center = OverlayCenter()
    @State private var space: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .environment(\.overlay, center)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { space = $0 }
            // While a card is open VoiceOver stays inside it (the card is modal), not the page behind.
            .accessibilityHidden(center.sheet != nil)
            .overlay {
                ZStack(alignment: .bottom) {
                    if let sheet = center.sheet {
                        Theme.scrim
                            .ignoresSafeArea()
                            .onTapGesture { center.dismiss() }
                            .transition(.opacity)
                            .accessibilityLabel("Close")
                            .accessibilityAddTraits(.isButton)
                        SheetCard(onDismiss: { center.dismiss() }) {
                            sheet.content
                        }
                        .id(sheet.id)
                        // Keep a strip of the page showing above even the tallest card, to tap and close.
                        .padding(.top, 40)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                        .environment(\.overlay, center)
                        .environment(\.overlaySpace, space)
                    }
                }
            }
            .overlay(alignment: .top) {
                if let toast = center.toast {
                    ToastView(toast: toast, onAction: { center.runToastAction() },
                              onDismiss: { withAnimation(Motion.sheet) { center.toast = nil } })
                        // Below the navigation bar's buttons, which sit in the top safe area.
                        .padding(.top, 58)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
            }
    }
}

/// The floating bottom card every overlay sits in. Drag down to close.
private struct SheetCard<Content: View>: View {
    let onDismiss: () -> Void
    @ViewBuilder var content: Content
    @State private var drag: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Theme.ash.opacity(0.5))
                .frame(width: 40, height: 5)
                .padding(.top, 10)
                .padding(.bottom, 6)
            // Scrolls only when the card is taller than the screen (large text, short screens), so its buttons
            // are always reachable.
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxWidth: .infinity)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 34, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).strokeBorder(Theme.rule))
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .offset(y: max(drag, 0))
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { drag = $0.translation.height }
                .onEnded { value in
                    if value.translation.height > 110 || value.predictedEndTranslation.height > 260 {
                        onDismiss()
                    } else {
                        withAnimation(Motion.sheet) { drag = 0 }
                    }
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, onDismiss)
        .onAppear {
            // Tell VoiceOver the screen changed, so it moves into the card (to its title) and reads it.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                AccessibilityNotification.ScreenChanged(nil).post()
            }
        }
    }
}

private struct ToastView: View {
    let toast: OverlayCenter.Toast
    let onAction: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: toast.icon)
                .accessibilityHidden(true)
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(Theme.ink)
                .frame(width: 24, height: 24)
                .background(Theme.signal, in: Circle())
            Text(toast.text)
                .font(.system(size: TypeScale.size(15), weight: .semibold))
                .foregroundStyle(Theme.chalk)
                .lineLimit(2)
            if let title = toast.actionTitle {
                Button(action: onAction) {
                    Text(title)
                        .font(.system(size: TypeScale.size(14), weight: .bold))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 30)
                        .background(Theme.chalk, in: Capsule())
                        .padding(.vertical, -1)
                        .minimumHitTarget(width: false)
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, toast.actionTitle == nil ? 16 : 6)
        .padding(.vertical, toast.actionTitle == nil ? 8 : 1)
        .background(Theme.steel, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.rule))
        .contentShape(Capsule())
        // Plain toasts close on tap; ones with an action (Undo) wait, so the tap reaches the button.
        .onTapGesture { if toast.actionTitle == nil { onDismiss() } }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: toast.actionTitle ?? "Dismiss") { toast.actionTitle == nil ? onDismiss() : onAction() }
        .accessibilityAction(.escape, onDismiss)
    }
}

// MARK: Shared pieces

/// Title and optional subtitle at the top of a sheet.
struct SheetHeader: View {
    let title: String?
    var subtitle: String?

    var body: some View {
        if title != nil || subtitle != nil {
            VStack(alignment: .leading, spacing: 4) {
                if let title {
                    Text(title).font(.display(20, .heavy)).foregroundStyle(Theme.chalk)
                        .accessibilityAddTraits(.isHeader)
                }
                if let subtitle {
                    Text(subtitle).font(.system(size: TypeScale.size(15))).foregroundStyle(Theme.ash)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.top, 6)
            .padding(.bottom, 14)
        }
    }
}

/// Scrolls only when the content is taller than most of the screen.
struct SheetScroll<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var height: CGFloat?
    @Environment(\.overlaySpace) private var space

    var body: some View {
        ScrollView {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(height ?? 0, space > 0 ? space * 0.8 : 600))
    }
}

// MARK: Menus

/// One row of an in-app menu.
struct MenuItem: Identifiable {
    enum Kind {
        case action(() -> Void)
        case submenu(title: String, [[MenuItem]])
    }

    let id = UUID()
    var title: String
    var subtitle: String?
    var icon: String?
    var destructive = false
    var checked = false
    var disabled = false
    var kind: Kind

    static func action(_ title: String, icon: String? = nil, subtitle: String? = nil, destructive: Bool = false,
                       checked: Bool = false, disabled: Bool = false, _ action: @escaping () -> Void) -> MenuItem {
        MenuItem(title: title, subtitle: subtitle, icon: icon, destructive: destructive, checked: checked,
                 disabled: disabled, kind: .action(action))
    }

    static func submenu(_ title: String, icon: String? = nil, subtitle: String? = nil, _ sections: [[MenuItem]]) -> MenuItem {
        MenuItem(title: title, subtitle: subtitle, icon: icon, kind: .submenu(title: title, sections))
    }
}

/// Grouped rows of actions. Submenus slide in within the same card.
struct ActionMenu: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String?
    let subtitle: String?
    let sections: [[MenuItem]]

    @Environment(\.overlay) private var overlay
    @State private var stack: [(title: String, sections: [[MenuItem]])] = []
    @State private var forward = true

    var body: some View {
        let page = stack.last
        VStack(spacing: 0) {
            if let page {
                HStack(spacing: 10) {
                    Button {
                        forward = false
                        withAnimation(Motion.snappy) { _ = stack.popLast() }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Theme.chalk)
                            .frame(width: 34, height: 34)
                            .background(Theme.steel, in: Circle())
                            .minimumHitTarget()
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Back")
                    Text(page.title).font(.display(18, .heavy)).foregroundStyle(Theme.chalk)
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)
                .padding(.bottom, 12)
            } else {
                SheetHeader(title: title, subtitle: subtitle)
            }
            SheetScroll {
                VStack(spacing: 12) {
                    ForEach(Array((page?.sections ?? sections).enumerated()), id: \.offset) { _, section in
                        VStack(spacing: 0) {
                            ForEach(Array(section.enumerated()), id: \.element.id) { index, item in
                                if index > 0 {
                                    Rectangle().fill(Theme.rule).frame(height: 1).padding(.leading, item.icon == nil ? 18 : 62)
                                }
                                MenuRow(item: item) { tap(item) }
                            }
                        }
                        .background(Theme.steel.opacity(0.55), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
            .id(stack.count)
            .transition(reduceMotion ? .opacity
                        : .asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                                      removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
        }
        .clipped()
    }

    private func tap(_ item: MenuItem) {
        switch item.kind {
        case let .action(action):
            overlay.dismiss(then: action)
        case let .submenu(title, sections):
            Haptics.select()
            forward = true
            withAnimation(Motion.snappy) { stack.append((title, sections)) }
        }
    }
}

private struct MenuRow: View {
    let item: MenuItem
    let action: () -> Void

    var body: some View {
        let tint = item.destructive ? Theme.Plate.red : Theme.chalk
        Button(action: action) {
            HStack(spacing: 14) {
                if let icon = item.icon {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 34, height: 34)
                        .background(item.destructive ? Theme.Plate.red.opacity(0.16) : Theme.steel, in: Circle())
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.system(size: TypeScale.size(16), weight: .semibold)).foregroundStyle(tint)
                    if let subtitle = item.subtitle {
                        Text(subtitle).font(.system(size: TypeScale.size(13))).foregroundStyle(Theme.ash)
                    }
                }
                Spacer(minLength: 8)
                if item.checked {
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .heavy)).foregroundStyle(Theme.signal)
                } else if case .submenu = item.kind {
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.ash)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, item.icon == nil ? 15 : 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowStyle())
        .disabled(item.disabled)
        .opacity(item.disabled ? 0.35 : 1)
        .accessibilityAddTraits(item.checked ? .isSelected : [])
    }
}

private struct MenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Theme.chalk.opacity(configuration.isPressed ? 0.07 : 0))
    }
}

// MARK: Choosing an option

struct Choice<Value: Hashable>: Identifiable {
    var id: Value { value }
    let value: Value
    let title: String
    var detail: String?
    var icon: String?

    init(_ value: Value, _ title: String, detail: String? = nil, icon: String? = nil) {
        self.value = value
        self.title = title
        self.detail = detail
        self.icon = icon
    }
}

enum ChoiceLayout {
    /// One row per option.
    case list
    /// Tiles in a grid; good for short values like times or numbers.
    case grid(columns: Int)
}

struct ChoiceSheet<Value: Hashable>: View {
    let title: String
    let subtitle: String?
    let options: [Choice<Value>]
    let selected: Value?
    let layout: ChoiceLayout
    let onSelect: (Value) -> Void

    @Environment(\.overlay) private var overlay

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: title, subtitle: subtitle)
            SheetScroll {
                Group {
                    switch layout {
                    case .list:
                        VStack(spacing: 0) {
                            ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                                if index > 0 { Rectangle().fill(Theme.rule).frame(height: 1).padding(.leading, 18) }
                                MenuRow(item: .action(option.title, icon: option.icon, subtitle: option.detail,
                                                      checked: option.value == selected) {}) { pick(option.value) }
                            }
                        }
                        .background(Theme.steel.opacity(0.55), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    case let .grid(columns):
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                            ForEach(options) { option in
                                let on = option.value == selected
                                Button { pick(option.value) } label: {
                                    VStack(spacing: 2) {
                                        Text(option.title)
                                            .font(.number(18, .bold))
                                            .foregroundStyle(on ? Theme.ink : Theme.chalk)
                                            // Times like "1:30" stay on one line in narrow tiles at large text sizes.
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.5)
                                            .padding(.horizontal, 4)
                                        if let detail = option.detail {
                                            Text(detail)
                                                .font(.system(size: TypeScale.size(11), weight: .medium))
                                                .foregroundStyle(on ? Theme.ink.opacity(0.7) : Theme.ash)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.center)
                                                .padding(.horizontal, 6)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, minHeight: option.detail == nil ? 54 : 62)
                                    .background(on ? Theme.chalk : Theme.steel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                }
                                .buttonStyle(.pressable)
                                .accessibilityLabel([option.title, option.detail].compactMap { $0 }.joined(separator: ", "))
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
    }

    private func pick(_ value: Value) {
        Haptics.select()
        onSelect(value)
        overlay.dismiss()
    }
}

// MARK: Confirm and prompt

struct ConfirmSheet: View {
    let title: String
    let message: String?
    let confirmTitle: String
    let destructive: Bool
    let cancelTitle: String
    let onCancel: (() -> Void)?
    let action: () -> Void

    @Environment(\.overlay) private var overlay

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if destructive {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Theme.Plate.red)
                    .frame(width: 48, height: 48)
                    .background(Theme.Plate.red.opacity(0.15), in: Circle())
                    .padding(.horizontal, 22)
                    .padding(.top, 4)
                    .padding(.bottom, 14)
            }
            SheetHeader(title: title, subtitle: message)
            VStack(spacing: 10) {
                Button(confirmTitle) {
                    if destructive { Haptics.warn() }
                    overlay.dismiss(then: action)
                }
                .buttonStyle(PrimaryButtonStyle(large: true, fill: destructive ? Theme.Plate.red : Theme.chalk,
                                                text: destructive ? Theme.chalk : Theme.ink))
                Button(cancelTitle) {
                    if let onCancel { overlay.dismiss(then: onCancel) } else { overlay.dismiss() }
                }
                .buttonStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
    }
}

struct PromptSheet: View {
    let title: String
    let placeholder: String
    let initial: String
    let confirmTitle: String
    let action: (String) -> Void

    @Environment(\.overlay) private var overlay
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(title: title)
            TextField(placeholder, text: $text)
                .font(.system(size: TypeScale.size(18), weight: .semibold))
                .foregroundStyle(Theme.chalk)
                .padding(.horizontal, 16)
                .frame(minHeight: 54)
                .background(Theme.steel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.chalk.opacity(focused ? 0.4 : 0), lineWidth: 1.5))
                .focused($focused)
                .submitLabel(.done)
                .onSubmit(submit)
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            HStack(spacing: 10) {
                Button("Cancel") { overlay.dismiss() }
                    .buttonStyle(.secondary)
                Button(confirmTitle, action: submit)
                    .buttonStyle(.primary)
                    .disabled(trimmed.isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
        .onAppear {
            text = initial
            focused = true
        }
    }

    private func submit() {
        let value = text.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return }
        focused = false
        overlay.dismiss(then: { action(value) })
    }
}

extension SetKind {
    static var choices: [Choice<SetKind>] {
        allCases.map { Choice($0, $0.label, detail: $0.explanation) }
    }
}
