// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// The app's theme roles beyond the designer's kit (MagHopDesignSystem.swift), taken from the
// design reference `design/MagHop-iOS.html` (the `:root[data-design=pop]` variables) and the
// handoff in design/README.md → Themes and color schemes. See docs/theming.md.

extension MagHopPalette {
    /// Sets the roles that the kit's palette does not carry, for a theme and a scheme.
    mutating func applyAppRoles(of theme: MagHopTheme, dark: Bool) {
        let color = MagHopPalette.color
        // Both dark themes share a blue that carries the white thumb; Light uses the accent.
        switchOn = dark ? color(0x2777E9) : accent
        switch theme {
        case .pop:
            muted = color(dark ? 0xBEC1CE : 0x525562)
            body = color(dark ? 0xE6E7EF : 0x292B34)
            hairline = color(dark ? 0x41434C : 0xD9D9DF)
            fill = color(dark ? 0x24252C : 0xECECEF)
            softAccent = color(dark ? 0x252F55 : 0xE9EDFF)
            // Light: a cobalt conversation header. Dark: graphite, like the canvas.
            header = color(dark ? 0x101114 : 0x0A32E5)
            headerText = color(0xFFFFFF)
            lime = color(0xDDFF29)
            inkOnLime = color(0x101114)
            filterSelected = color(0x0A32E5)
            filterSelectedText = color(0xFFFFFF)
            unreadBadge = lime
            unreadBadgeText = inkOnLime
            chatsTitle = dark ? ink : color(0x0A32E5)
        case .glass:
            // Reference values for samples. Glass screens keep the system colors and materials
            // (see `MagHopThemedStyle`), so that Glass is exactly the original look.
            muted = color(dark ? 0xA8B7CC : 0x526174)
            body = color(dark ? 0xD3DBEA : 0x3F4858)
            hairline = color(dark ? 0x354256 : 0xDBE1EC)
            fill = color(dark ? 0x1B2534 : 0xF3F6FB)
            softAccent = color(dark ? 0x1B2A44 : 0xE8F0FD)
            header = canvas
            headerText = ink
            lime = action
            inkOnLime = actionText
            // Dark: a deep fill under white text; `accent` there is for links only.
            filterSelected = dark ? color(0x264D86) : accent
            filterSelectedText = color(0xFFFFFF)
            unreadBadge = accent
            unreadBadgeText = color(0xFFFFFF)
            chatsTitle = ink
        }
    }
}

/// The device behind the few color roles that the design sets apart for iPhone.
enum MagHopDevice {
    /// Whether the app runs on iPhone; false on iPad and Mac.
    @MainActor static var isPhone: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    /// Whether the app runs on the Mac, whose panels have text of fixed sizes.
    static var isMac: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }
}

extension MagHopTheme {
    /// The diameter of the avatars in list rows (Chats, peers, contacts): 52 pt in Pop,
    /// 44 pt in Glass.
    var listAvatarSize: CGFloat {
        self == .pop ? 52 : 44
    }

    /// The weight of large screen titles: heavy in Pop (850 in the reference), bold in Glass.
    var titleWeight: Font.Weight {
        self == .pop ? .heavy : .bold
    }

    /// The weight of the Chats heading: black in Pop (900 in the reference), bold in Glass.
    var chatsTitleWeight: Font.Weight {
        self == .pop ? .black : .bold
    }

    /// The weight of the names in list rows: heavy in Pop (800), semibold (Headline) in Glass.
    var listTitleWeight: Font.Weight {
        self == .pop ? .heavy : .semibold
    }

    /// Whether the theme uses the system materials (Liquid Glass) for navigation and controls.
    /// Pop draws solid surfaces instead.
    var usesSystemMaterials: Bool {
        self == .glass
    }
}

extension MagHopTheme {
    /// Supporting text on the canvas, a neutral row or a white card of the light iPhone screens
    /// (design/Implementation-review-2026-12-23.md, 2): an opaque color, readable at caption
    /// size. Nil where the system's secondary stays: in Dark, with Increase Contrast, and on
    /// iPad and Mac.
    func supportingText(scheme: ColorScheme, contrast: ColorSchemeContrast, isPhone: Bool) -> Color? {
        guard isPhone, scheme == .light, contrast == .standard else { return nil }
        return self == .pop ? palette(for: .light).muted : MagHopPalette.color(0x475970)
    }
}

/// The foreground of supporting text; see `MagHopTheme.supportingText(scheme:contrast:isPhone:)`.
private struct MagHopSupportingTextModifier: ViewModifier {
    /// The style where the theme sets no color of its own.
    let standard: AnyShapeStyle
    let isTinted: Bool
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// The content in the theme's color, or in `standard`.
    func body(content: Content) -> some View {
        let color = isTinted ? nil : theme.supportingText(scheme: scheme, contrast: contrast, isPhone: MagHopDevice.isPhone)
        content.foregroundStyle(color.map { AnyShapeStyle($0) } ?? standard)
    }
}

extension View {
    /// Colors supporting text: previews, times, neutral receipts and notes. It is opaque in
    /// Light on iPhone and `standard`, by default the system's secondary, elsewhere. Text on a
    /// tinted fill, such as our own bubble, passes `isTinted` and keeps `standard` everywhere.
    func magHopSupportingText(
        otherwise standard: some ShapeStyle = HierarchicalShapeStyle.secondary, isTinted: Bool = false
    ) -> some View {
        modifier(MagHopSupportingTextModifier(standard: AnyShapeStyle(standard), isTinted: isTinted))
    }
}

/// A themed color role that resolves from the environment: the palette of the active theme in
/// Pop, the app's original system color in Glass. Use it wherever a `ShapeStyle` is accepted
/// (`.background`, `.fill`, `.foregroundStyle`, `.tint`, `.strokeBorder`, …); it follows theme
/// and color scheme changes without rebuilding the view.
struct MagHopThemedStyle: ShapeStyle {
    /// The roles.
    enum Role: Sendable {
        /// The screen background.
        case canvas
        /// The background of a group of rows or a card.
        case group
        /// The background of a text field.
        case field
        /// The outline of a group of rows.
        case groupStroke
        /// The muted grey fill of the iPad contact pane's groups: the ink at 6 % over the pane
        /// (`--muted-fill` on the iPad boards), with no outline.
        case mutedFill
        /// Links, symbols, selection checkmarks, informational text and quiet actions.
        case accent
        /// The accent behind a white symbol, and the connection in progress: Glass keeps the
        /// system hue here, deeper than its dark `accent`.
        case accentFill
        /// The fill of the primary action.
        case action
        /// The text on `action`.
        case actionText
        /// The soft fill of informational notices and hero symbols.
        case infoFill
    }

    /// The role resolved.
    let role: Role

    /// The color of the role in the environment's theme and color scheme.
    func resolve(in environment: EnvironmentValues) -> Color {
        let theme = environment.magHopTheme
        let palette = theme.palette(for: environment.colorScheme)
        // Glass on iPhone Duo has the roles of its boards (design/duo), except that Increase
        // Contrast keeps the system's own accent.
        let hasDuoRoles = environment.isDuo && !(role == .accent && environment.colorSchemeContrast == .increased)
        guard theme == .pop || hasDuoRoles else {
            // Increase Contrast keeps the system's own hue.
            return role == .accent && environment.colorSchemeContrast == .standard ? palette.accent : Self.original(role)
        }
        switch role {
        case .canvas: return environment.usesSideSurface ? palette.surface : palette.canvas
        case .group: return palette.surface
        case .field: return palette.surface
        case .groupStroke: return palette.hairline
        case .mutedFill: return palette.ink.opacity(0.06)
        case .accent, .accentFill: return palette.accent
        case .action: return palette.action
        case .actionText: return palette.actionText
        case .infoFill: return palette.softAccent
        }
    }

    /// The app's colors before the themes, which Glass keeps, except for `accent`: it takes the
    /// palette's value unless Increase Contrast is on.
    static func original(_ role: Role) -> Color {
        switch role {
        case .canvas: MagHopSurface.systemBackground
        case .group: MagHopSurface.systemGroup
        case .field: MagHopSurface.systemGroup
        case .groupStroke: Color.secondary.opacity(0.15)
        case .mutedFill: Color.primary.opacity(0.06)
        case .accent, .accentFill: MagHopStyle.accent
        case .action: MagHopStyle.accent
        case .actionText: .white
        case .infoFill: MagHopTone.infoFill
        }
    }

    /// A view filled with the role that extends under the safe areas, for
    /// `.background(MagHopSurface.background.ignoresSafeArea())`.
    func ignoresSafeArea(_ regions: SafeAreaRegions = .all, edges: Edge.Set = .all) -> some View {
        Rectangle().fill(self).ignoresSafeArea(regions, edges: edges)
    }

    /// A view filled with the role, for places that need a view rather than a style.
    var view: some View {
        Rectangle().fill(self)
    }

    /// The screen background.
    static let canvas = MagHopThemedStyle(role: .canvas)
    /// The background of a group of rows or a card.
    static let group = MagHopThemedStyle(role: .group)
    /// The background of a text field.
    static let field = MagHopThemedStyle(role: .field)
    /// The outline of a group of rows.
    static let groupStroke = MagHopThemedStyle(role: .groupStroke)
    /// The muted grey fill of the iPad contact pane's groups.
    static let mutedFill = MagHopThemedStyle(role: .mutedFill)
    /// Links, symbols, selection checkmarks, informational text and quiet actions.
    static let accent = MagHopThemedStyle(role: .accent)
    /// The accent behind a white symbol, and the connection in progress.
    static let accentFill = MagHopThemedStyle(role: .accentFill)
    /// The fill of the primary action.
    static let action = MagHopThemedStyle(role: .action)
    /// The text on the primary action.
    static let actionText = MagHopThemedStyle(role: .actionText)
    /// The soft fill of informational notices and hero symbols.
    static let infoFill = MagHopThemedStyle(role: .infoFill)
}

extension View {
    /// A large screen title in the theme's weight: heavy in Pop, bold in Glass.
    func magHopLargeTitle() -> some View {
        modifier(MagHopLargeTitleModifier())
    }

    /// The Back arrow of a toolbar in the label color, as the system draws its own; without it
    /// the button takes the app's accent. The Mac keeps its own look.
    @ViewBuilder
    func backArrowTint() -> some View {
        #if os(iOS)
        tint(.primary)
        #else
        self
        #endif
    }

    /// The theme's canvas behind the whole screen, under the safe areas.
    func magHopCanvas() -> some View {
        background(MagHopSurface.background.ignoresSafeArea())
    }

    /// The screen insets: `standard` on both edges and `top` above (when given), or inside a
    /// Mac Settings pane the grid's 21/27 pt leading/trailing insets and one shared top inset,
    /// so pane titles stay put when switching panes (design/macos/prefs.css).
    func magHopScreenInsets(_ standard: CGFloat = MagHopStyle.screenInset, top: CGFloat? = nil) -> some View {
        modifier(MagHopScreenInsetsModifier(standard: standard, top: top))
    }

    /// A note under a group: 12 pt with 3 pt side insets inside a Mac Settings pane
    /// (design/macos/prefs.css `.pref-note`), the secondary subheadline with 4 pt insets elsewhere.
    func magHopSettingsNote() -> some View {
        modifier(MagHopSettingsNoteModifier())
    }

    /// The insets of a row in a group: inside a Mac Settings pane the grid's 12 pt sides, 7 pt
    /// above and below and a 43 pt minimum height (`.pref-row`); elsewhere `horizontal`,
    /// `vertical` and `minHeight`.
    func magHopGroupRowInsets(horizontal: CGFloat = 16, vertical: CGFloat = 0, minHeight: CGFloat) -> some View {
        modifier(MagHopGroupRowInsetsModifier(horizontal: horizontal, vertical: vertical, minHeight: minHeight))
    }

    /// The insets of a divider between rows of a group: 12 pt on both sides inside a Mac
    /// Settings pane (`.pref-row + .pref-row`), `leading` elsewhere.
    func magHopGroupDividerInsets(leading: CGFloat) -> some View {
        modifier(MagHopGroupDividerInsetsModifier(leading: leading))
    }
}

/// The Mac Settings grid's row and note metrics (design/macos/prefs.css).
extension MagHopStyle {
    /// The minimum height of a row in a Settings group (`.pref-row`).
    static let settingsRowHeight: CGFloat = 43
    /// The side inset of a row inside a Settings group (`.pref-group`).
    static let settingsRowInset: CGFloat = 12
    /// The size of a note under a Settings group (`.pref-note`).
    static let settingsNoteSize: CGFloat = 12
}

/// A group note in the Mac Settings grid's 12 pt, or the standard subheadline.
private struct MagHopSettingsNoteModifier: ViewModifier {
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The note's font, color, wrapping and side insets.
    func body(content: Content) -> some View {
        content
            .font(settingsPane ? .system(size: MagHopStyle.settingsNoteSize) : .subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, settingsPane ? 3 : 4)
    }
}

/// A group divider's insets in the Mac Settings grid, or the given leading one.
private struct MagHopGroupDividerInsetsModifier: ViewModifier {
    let leading: CGFloat
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The divider with its insets.
    func body(content: Content) -> some View {
        if settingsPane {
            content.padding(.horizontal, MagHopStyle.settingsRowInset)
        } else {
            content.padding(.leading, leading)
        }
    }
}

/// A group row's insets in the Mac Settings grid, or the given ones.
private struct MagHopGroupRowInsetsModifier: ViewModifier {
    let horizontal: CGFloat
    let vertical: CGFloat
    let minHeight: CGFloat
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The row with its insets and minimum height.
    func body(content: Content) -> some View {
        if settingsPane {
            content
                .padding(.horizontal, MagHopStyle.settingsRowInset)
                .padding(.vertical, 7)
                .frame(minHeight: MagHopStyle.settingsRowHeight)
        } else {
            content
                .padding(.horizontal, horizontal)
                .padding(.vertical, vertical)
                .frame(minHeight: minHeight)
        }
    }
}

extension EnvironmentValues {
    /// True inside a pane of the Mac Settings window, whose screens share one desktop grid:
    /// 22 pt pane titles and 21/27 pt content insets. Also in the Mac's Connection and
    /// Activity log sheets, which show the same screens. Always false on iOS.
    @Entry var magHopSettingsPane = false
    /// Whether rows of a Mac Settings pane show their leading symbols. Off in the preference
    /// panes (Profile, Appearance, Voice notes, Notifications and Privacy, with the screens
    /// they open), whose boards drop them; on in Identity and the network panes.
    @Entry var magHopSettingsRowSymbols = true
    /// True on a screen pushed over a Mac Settings pane, whose title then leads with the round
    /// Back button instead of the window toolbar's. Flows with their own Back turn it off.
    @Entry var magHopSettingsPushed = false
    /// What the round Back button of a Mac Settings screen does instead of going back one
    /// screen: a flow with its own steps (the import) steps back through them. Nil goes back.
    @Entry var magHopSettingsBack: (@MainActor () -> Void)? = nil
}

/// The Mac Settings grid's content insets inside a Settings pane, the standard ones elsewhere.
private struct MagHopScreenInsetsModifier: ViewModifier {
    let standard: CGFloat
    let top: CGFloat?
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The content with its insets.
    func body(content: Content) -> some View {
        if settingsPane {
            content
                .padding(.leading, MagHopStyle.settingsLeadingInset)
                .padding(.trailing, MagHopStyle.settingsTrailingInset)
                .padding(.top, top == nil ? 0 : MagHopStyle.settingsPaneTop)
        } else {
            content
                .padding(.horizontal, standard)
                .padding(.top, top ?? 0)
        }
    }
}

/// Applies the large title font in the theme's weight.
private struct MagHopLargeTitleModifier: ViewModifier {
    @Environment(\.magHopTheme) private var theme
    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.magHopSettingsPushed) private var settingsPushed

    /// The content with the title font: the 22 pt pane title inside a Mac Settings pane, led by
    /// the round Back button on a screen pushed over the pane.
    func body(content: Content) -> some View {
        if settingsPane {
            #if os(macOS)
            if settingsPushed {
                HStack(spacing: 8) {
                    MacSettingsBackButton()
                    content.font(.system(size: MagHopStyle.settingsPaneTitle, weight: theme.titleWeight))
                }
                // The round button replaces the window toolbar's back button (`.pref-heading`).
                .navigationBarBackButtonHidden(true)
            } else {
                content.font(.system(size: MagHopStyle.settingsPaneTitle, weight: theme.titleWeight))
            }
            #else
            content.font(.system(size: MagHopStyle.settingsPaneTitle, weight: theme.titleWeight))
            #endif
        } else {
            content.font(.largeTitle.weight(theme.titleWeight))
        }
    }
}

#if os(macOS)
/// Back on a screen pushed over a Mac Settings pane (`.pref-heading button` in
/// design/macos/prefs.css): a 28 pt circle on the surface with a hairline and a chevron, beside
/// the title. It goes back one screen, also with ⌘[.
struct MacSettingsBackButton: View {
    /// What Back does; nil uses the screen's `magHopSettingsBack`, else goes back one screen.
    var action: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.magHopSettingsBack) private var settingsBack

    /// The round button.
    var body: some View {
        Button {
            if let action {
                action()
            } else if let settingsBack {
                settingsBack()
            } else {
                dismiss()
            }
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 28, height: 28)
                .background(MagHopSurface.group, in: Circle())
                .overlay(Circle().strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut("[", modifiers: .command)
        .help("Back")
        .accessibilityLabel("Back")
    }
}

extension View {
    /// Leads a Mac Settings screen whose title is not a leading heading (the App Lock PIN
    /// screens, centered in the pane) with the round Back button on its own row at the pane's
    /// insets, in place of the window toolbar's back button. `action` is what Back does; nil goes
    /// back one screen. Without `shows` (a step with a Back of its own) only the toolbar's
    /// back button stays hidden. Outside a Settings pane the screen is unchanged.
    func macSettingsBackRow(action: (() -> Void)?, shows: Bool = true) -> some View {
        modifier(MacSettingsBackRowModifier(action: action, shows: shows))
    }
}

/// The row of `macSettingsBackRow(action:)`.
private struct MacSettingsBackRowModifier: ViewModifier {
    let action: (() -> Void)?
    let shows: Bool
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The content under the row, inside a Settings pane.
    func body(content: Content) -> some View {
        if settingsPane {
            content
                // The centered title must not lead with a second Back.
                .environment(\.magHopSettingsPushed, false)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if shows {
                        HStack {
                            MacSettingsBackButton(action: action)
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, MagHopStyle.settingsLeadingInset)
                        .padding(.trailing, MagHopStyle.settingsTrailingInset)
                        .padding(.top, MagHopStyle.settingsPaneTop)
                    }
                }
                .navigationBarBackButtonHidden(true)
        } else {
            content
        }
    }
}
#endif

/// The fill and the initials color of a peer avatar.
struct MagHopAvatarTone {
    /// The circle.
    let fill: Color
    /// The initials.
    let text: Color
}

extension MagHopTheme {
    /// The tone of a contact without a photo, the same on every screen: the only rule for it.
    /// It comes from the first byte of the LXMF address and never from the name, which can change
    /// and be copied. Pop has the tones of the Chats rows (`.inbox-avatar`), Glass the four of the
    /// messaging mockups. Another rule or order gives contacts another color after an update.
    func avatarTone(for destination: Data, dark: Bool) -> MagHopAvatarTone {
        let tones = avatarTones(dark: dark)
        return tones[Int(destination.first ?? 0) % tones.count]
    }

    /// The avatar tones of this theme, in a fixed order.
    private func avatarTones(dark: Bool) -> [MagHopAvatarTone] {
        /// The tone of a fill and its initials, for Light or Dark.
        func tone(light: (fill: UInt32, text: UInt32), dark darkTone: (fill: UInt32, text: UInt32)) -> MagHopAvatarTone {
            let tone = dark ? darkTone : light
            return MagHopAvatarTone(fill: MagHopPalette.color(tone.fill), text: MagHopPalette.color(tone.text))
        }
        if self == .pop {
            return [
                // Deep violet on lavender in Light, white on teal in Dark.
                tone(light: (0xE5DAFA, 0x403765), dark: (0x29616A, 0xFFFFFF)),
                // Iris.
                tone(light: (0xBDDFFF, 0x0B4085), dark: (0x50667D, 0xFFFFFF)),
                // Lime.
                tone(light: (0xDDFF29, 0x101114), dark: (0xDDFF29, 0x101114)),
            ]
        }
        return [
            // Blue, sage, plum and sand.
            tone(light: (0xE3ECFC, 0x0B5BD3), dark: (0x22345A, 0xA9C5FF)),
            tone(light: (0xE0F0E7, 0x2D6B4D), dark: (0x203A2D, 0xA6D9BC)),
            tone(light: (0xF3E2EE, 0x7A3B69), dark: (0x3A2537, 0xE7B6D9)),
            tone(light: (0xF6EAD9, 0x8A5A1E), dark: (0x3C3024, 0xEBCB9B)),
        ]
    }

    /// The three strokes beside the Chats heading: ink in Pop Light, lime in Pop Dark, none in
    /// Glass.
    func chatsRays(dark: Bool) -> Color {
        guard self == .pop else { return .clear }
        return MagHopPalette.color(dark ? 0xDDFF29 : 0x101114)
    }
}

/// The environment key of `usesSideSurface`.
private struct MagHopSideSurfaceKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether screens in this subtree stand on a side surface rather than the reading canvas:
    /// the Mac inspector, whose base is Pop's surface (`#FFFFFF` / `#1D1E23`). Off elsewhere.
    var usesSideSurface: Bool {
        get { self[MagHopSideSurfaceKey.self] }
        set { self[MagHopSideSurfaceKey.self] = newValue }
    }
}
