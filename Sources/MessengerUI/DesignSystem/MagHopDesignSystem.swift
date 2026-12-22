// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

// Copied from design/kit/MagHopDesignSystem.swift (the designer's SwiftUI kit).
// Adapted only to compile in the Swift package and to keep Glass identical to the app's
// original look: UIKit code is guarded with `#if canImport(UIKit)` and has an AppKit fallback,
// the iOS 26 check also names macOS, declarations carry documentation comments, the stored
// preferences are parsed by `AppearancePreferences` (MessengerCore), and the app's extra
// palette roles live in MagHopThemeRoles.swift. Keep the names and values in sync with the kit.
// See docs/theming.md.
import MessengerCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// MagHop’s iOS design reference. Layout values are in points.
enum MagHopStyle {
    static let screenInset: CGFloat = 25
    /// The Mac Settings grid: leading and trailing content insets and the pane title size.
    static let settingsLeadingInset: CGFloat = 21
    static let settingsTrailingInset: CGFloat = 27
    static let settingsPaneTitle: CGFloat = 22
    static let settingsGroupRadius: CGFloat = 14
    static let settingsPaneTop: CGFloat = 12
    static let actionGap: CGFloat = 10
    static let groupGap: CGFloat = 18
    static let groupRadius: CGFloat = 19
    static let fieldHeight: CGFloat = 48
    static let actionHeight: CGFloat = 49
    static let minimumTarget: CGFloat = 44
    static let signalCycle: TimeInterval = 4.8
    static let confirmationDuration: TimeInterval = 0.32

    // In Dark Mode and Increase Contrast, use the system's adaptive hues.
    #if canImport(UIKit)
    static let accent = adaptiveColor(0x075AE9, system: .systemBlue)
    static let connected = adaptiveColor(0x12A76C, system: .systemGreen)
    static let error = adaptiveColor(0xA12729, system: .systemRed)

    /// The designer's light color, or the system hue in Dark Mode and Increase Contrast.
    private static func adaptiveColor(_ rgb: UInt32, system: UIColor) -> Color {
        let light = UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                            green: CGFloat((rgb >> 8) & 255) / 255,
                            blue: CGFloat(rgb & 255) / 255,
                            alpha: 1)
        return Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark || traits.accessibilityContrast == .high {
                return system.resolvedColor(with: traits)
            }
            return light
        })
    }
    #else
    static let accent = adaptiveColor(0x075AE9, system: .systemBlue)
    static let connected = adaptiveColor(0x12A76C, system: .systemGreen)
    static let error = adaptiveColor(0xA12729, system: .systemRed)

    /// The designer's light color, or the system hue in Dark Mode (macOS fallback of the kit).
    private static func adaptiveColor(_ rgb: UInt32, system: NSColor) -> Color {
        let light = NSColor(red: CGFloat((rgb >> 16) & 255) / 255,
                            green: CGFloat((rgb >> 8) & 255) / 255,
                            blue: CGFloat(rgb & 255) / 255,
                            alpha: 1)
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? system : light
        })
    }
    #endif
}

/// Persist these identifiers on the device independently of the color scheme.
enum MagHopTheme: String, CaseIterable {
    case pop, glass
    static let key = AppearancePreferences.Theme.key

    /// The option's name.
    var title: LocalizedStringKey { self == .pop ? "Pop" : "Glass" }

    /// The theme of a stored preference.
    init(_ preference: AppearancePreferences.Theme) {
        switch preference {
        case .pop: self = .pop
        case .glass: self = .glass
        }
    }

    /// The stored preference of this theme.
    var preference: AppearancePreferences.Theme {
        switch self {
        case .pop: .pop
        case .glass: .glass
        }
    }

    /// Build a palette from the effective scheme, including changes while following System.
    func palette(for scheme: ColorScheme) -> MagHopPalette {
        let dark = scheme == .dark
        var palette: MagHopPalette
        switch self {
        case .pop:
            palette = MagHopPalette(
                canvas: dark ? 0x101114 : 0xFAF9F5, ink: dark ? 0xFAFAFA : 0x101114,
                surface: dark ? 0x1D1E23 : 0xFFFFFF, accent: dark ? 0xA8BAFF : 0x0A32E5,
                action: dark ? 0xDDFF29 : 0x0A32E5, actionText: dark ? 0x101114 : 0xFFFFFF,
                incoming: dark ? 0x2B2C33 : 0xFFFFFF, edge: dark ? 0x33343B : 0x17171B,
                outgoing: dark ? 0x0A32E5 : 0xDDFF29, outgoingText: dark ? 0xFFFFFF : 0x101114
            )
        case .glass:
            palette = MagHopPalette(
                canvas: dark ? 0x10141C : 0xFCFCFF, ink: dark ? 0xEDF2FB : 0x121820,
                surface: dark ? 0x1B2534 : 0xFFFFFF, accent: dark ? 0x80AEFF : 0x075AE9,
                action: 0x164FB2, actionText: 0xFFFFFF,
                incoming: dark ? 0x1B2534 : 0xFFFFFF, edge: dark ? 0x36465A : 0xD5DFE9,
                outgoing: dark ? 0x204D8E : 0x145BBC, outgoingText: 0xFFFFFF
            )
        }
        // The app's roles beyond the kit (MagHopThemeRoles.swift).
        palette.applyAppRoles(of: self, dark: dark)
        return palette
    }
}

/// Semantic roles shared by the theme samples and app surfaces.
///
/// The first ten colors are the kit's. The `var` roles below them come from the design
/// reference (`design/MagHop-iOS.html`) and are filled in by `MagHopTheme.palette(for:)`; see
/// MagHopThemeRoles.swift and docs/theming.md.
struct MagHopPalette {
    let canvas, ink, surface, accent, action, actionText: Color
    let incoming, edge, outgoing, outgoingText: Color

    /// Secondary text.
    var muted: Color
    /// Body text of previews and helper lines, between `ink` and `muted`.
    var body: Color
    /// Hairlines: group outlines and row separators.
    var hairline: Color
    /// The quiet fill of the search field, the unselected filter chip and segmented controls.
    var fill: Color
    /// A soft tint of the accent: selected rows and informational fills.
    var softAccent: Color
    /// The conversation header (Pop Light: cobalt) and its text.
    var header: Color
    /// The text and symbols on `header`.
    var headerText: Color
    /// Pop's lime, used with `inkOnLime` for Add, unread counts and the card's avatar.
    var lime: Color
    /// Dark ink on `lime`.
    var inkOnLime: Color
    /// The selected filter chip and the selected segment, and their text.
    var filterSelected: Color
    /// The text on `filterSelected`.
    var filterSelectedText: Color
    /// The unread count badge.
    var unreadBadge: Color
    /// The text of the unread count badge.
    var unreadBadgeText: Color
    /// The large Chats heading (Pop Light: cobalt).
    var chatsTitle: Color
    /// The track of a switch that is on, under its white thumb. Deeper than `accent` in Dark.
    var switchOn: Color

    /// Convert the sRGB values from the design system once per palette.
    init(canvas: UInt32, ink: UInt32, surface: UInt32, accent: UInt32,
         action: UInt32, actionText: UInt32, incoming: UInt32, edge: UInt32,
         outgoing: UInt32, outgoingText: UInt32) {
        let color = MagHopPalette.color
        self.canvas = color(canvas)
        self.ink = color(ink)
        self.surface = color(surface)
        self.accent = color(accent)
        self.action = color(action)
        self.actionText = color(actionText)
        self.incoming = color(incoming)
        self.edge = color(edge)
        self.outgoing = color(outgoing)
        self.outgoingText = color(outgoingText)
        // Neutral placeholders; `applyAppRoles(of:dark:)` sets the theme's values.
        muted = self.ink.opacity(0.65)
        body = self.ink
        hairline = self.edge
        fill = self.surface
        softAccent = self.surface
        header = self.canvas
        headerText = self.ink
        lime = self.action
        inkOnLime = self.actionText
        filterSelected = self.accent
        filterSelectedText = self.surface
        unreadBadge = self.accent
        unreadBadgeText = self.surface
        chatsTitle = self.ink
        switchOn = self.accent
    }

    /// Decode one opaque RGB triplet.
    static func color(_ rgb: UInt32) -> Color {
        Color(.sRGB, red: Double(rgb >> 16) / 255,
              green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

/// The environment key of the active theme.
private struct MagHopThemeKey: EnvironmentKey {
    static let defaultValue = MagHopTheme.pop
}

extension EnvironmentValues {
    /// The active theme, set once at the window root by `magHopAppearance()`.
    var magHopTheme: MagHopTheme {
        get { self[MagHopThemeKey.self] }
        set { self[MagHopThemeKey.self] = newValue }
    }
}

/// Place this button in a safe-area inset and let its label wrap at large text sizes.
struct MagHopPrimaryButton: View {
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    let title: LocalizedStringKey
    let systemImage: String?
    /// Whether this is the Mac's compact 32 pt action, sized to its label (design/macos
    /// prefs.css `.pref-main`), instead of the full-width 49 pt one.
    let compact: Bool
    let action: () -> Void

    /// Creates the button. A leading symbol is decorative: the visible title stays its spoken
    /// label (the kit's `MagHopPrimaryButton`). `compact` makes the Mac's 32 pt action.
    init(title: LocalizedStringKey, systemImage: String? = nil, compact: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.compact = compact
        self.action = action
    }

    /// The capsule button with its label.
    private var button: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage).accessibilityHidden(true)
                }
                Text(title)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(compact ? .system(size: 13, weight: .semibold) : .headline)
            .padding(.horizontal, compact ? 16 : 0)
            .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 32 : MagHopStyle.actionHeight)
            .contentShape(Capsule())
        }
        .buttonBorderShape(.capsule)
    }

    /// Pop: a solid capsule. Glass: Liquid Glass.
    var body: some View {
        let colors = theme.palette(for: scheme)
        if theme == .pop {
            button.buttonStyle(.plain)
                // Disabled: the hairline fill and muted text of the reference
                // (`.mv-main:disabled`), so it reads as inactive on the canvas.
                .foregroundStyle(enabled ? colors.actionText : colors.muted)
                .background(enabled ? colors.action : colors.hairline, in: Capsule())
        } else {
            button.buttonStyle(.glassProminent).tint(MagHopStyle.accent)
        }
    }
}

/// A connection label is meaningful even when the status color is unavailable.
struct MagHopConnectionStatus: View {
    let isConnected: Bool

    /// The dot and the label, read together by VoiceOver.
    var body: some View {
        HStack(spacing: MagHopStyle.actionGap) {
            Circle()
                .fill(isConnected ? MagHopStyle.connected : .secondary)
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
            Text(isConnected ? "Connected" : "Disconnected")
                .font(.headline)
                .foregroundStyle(.primary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The color scheme preference, shared with iOS Settings through `Settings.bundle`.
enum MagHopAppearance: String, CaseIterable {
    case system, light, dark
    // Keep the existing key so upgrades retain the choice from iOS Settings.
    static let key = AppearancePreferences.ColorSchemeChoice.key

    /// The option's name.
    var title: LocalizedStringKey {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .system: return "System"
        }
    }

    /// The color scheme to force, or nil to follow the system.
    var scheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }

    /// The option of a stored preference.
    init(_ preference: AppearancePreferences.ColorSchemeChoice) {
        switch preference {
        case .system: self = .system
        case .light: self = .light
        case .dark: self = .dark
        }
    }
}

/// Reads the two stored preferences, each falling back on its own (see `AppearancePreferences`).
@MainActor
@propertyWrapper
struct MagHopAppearanceStorage: DynamicProperty {
    @AppStorage(MagHopTheme.key) private var themeValue = MagHopTheme.pop.rawValue
    @AppStorage(MagHopAppearance.key) private var schemeValue = MagHopAppearance.system.rawValue

    /// Creates the storage on the standard user defaults.
    init() {}

    /// The parsed preferences; setting writes both keys.
    var wrappedValue: AppearancePreferences {
        get { AppearancePreferences(themeValue: themeValue, colorSchemeValue: schemeValue) }
        nonmutating set {
            if themeValue != newValue.theme.rawValue {
                themeValue = newValue.theme.rawValue
            }
            if schemeValue != newValue.colorScheme.rawValue {
                schemeValue = newValue.colorScheme.rawValue
            }
        }
    }

    /// A binding to the preferences.
    var projectedValue: Binding<AppearancePreferences> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0 })
    }
}

/// Applies the stored theme and color scheme.
private struct MagHopAppearanceModifier: ViewModifier {
    @MagHopAppearanceStorage private var preferences
    @Environment(\.colorScheme) private var scheme

    /// Keep the view hierarchy intact so switching themes preserves navigation and drafts.
    ///
    /// The tint follows the kit for Pop; Glass keeps the app's original accent, so that it
    /// looks exactly as before the themes.
    func body(content: Content) -> some View {
        let theme = MagHopTheme(preferences.theme)
        let selection = MagHopAppearance(preferences.colorScheme)
        content
            .environment(\.magHopTheme, theme)
            .tint(theme == .pop ? theme.palette(for: selection.scheme ?? scheme).accent : MagHopStyle.accent)
            .preferredColorScheme(selection.scheme)
    }
}

extension View {
    /// Apply to the root view of the app's WindowGroup.
    func magHopAppearance() -> some View {
        modifier(MagHopAppearanceModifier())
    }
}
