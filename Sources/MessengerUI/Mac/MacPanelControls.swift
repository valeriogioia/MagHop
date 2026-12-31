// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

/// The buttons of the Mac panels and rows (`.mac-btn` in `design/macos/desktop.css`): a
/// 31 pt capsule with 13 pt semibold text and 15 pt insets. The iPad panels use the same
/// buttons at 44 pt with text that follows the text size (design/ipad/tablet.css). `main` is the primary action
/// fill, `plain` the surface with a hairline, `link` accent text without a fill, `danger` the
/// red fill of a destructive confirmation (`.pref-danger` in `design/macos/prefs.css`).
struct MacPanelButtonStyle: ButtonStyle {
    /// The looks of the boards.
    enum Kind {
        /// The primary action (Review, Add contact, Open System Settings…).
        case main
        /// A secondary action (Cancel).
        case plain
        /// A text action (Show my code, Open QR image…).
        case link
        /// A text action that leads to a destructive confirmation (`.net-link.net-danger` in
        /// design/macos/network.css): `link` in the red of failures, such as Remove server….
        case dangerLink
        /// A destructive confirmation (Delete identity).
        case danger
        /// A small suggestion inside a panel (`.pref-panel .pref-suggestions button`): the
        /// `plain` capsule at 23 pt with 11 pt text, such as Available in Personal status.
        case chip
    }

    let kind: Kind

    @Environment(\.isEnabled) private var isEnabled

    /// The capsule or the text, dimmed while pressed or disabled.
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(font)
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, horizontalInset)
            .frame(minHeight: minimumHeight)
            .background {
                switch kind {
                case .main:
                    // Disabled keeps the action's fill, faded, so the footer keeps its shape.
                    Capsule().fill(MagHopThemedStyle.action).opacity(isEnabled ? 1 : 0.4)
                case .plain, .chip:
                    Capsule().fill(MagHopSurface.field)
                        .overlay(Capsule().strokeBorder(ConversationStyle.hairline, lineWidth: 1))
                case .link, .dangerLink:
                    Color.clear
                case .danger:
                    Capsule().fill(Self.dangerFill).opacity(isEnabled ? 1 : 0.4)
                }
            }
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }

    /// The fill of a destructive confirmation, the same in every scheme (`.pref-danger`).
    static let dangerFill = MagHopPalette.color(0xC52625)

    /// The side inset of the label.
    private var horizontalInset: CGFloat {
        switch kind {
        case .link, .dangerLink: 4
        case .chip: 8
        case .main, .plain, .danger: 15
        }
    }

    /// The label's font.
    private var font: Font {
        #if os(macOS)
        .system(size: kind == .chip ? 11 : 13, weight: .semibold)
        #else
        .subheadline.weight(.semibold)
        #endif
    }

    /// The least height of the button.
    private var minimumHeight: CGFloat {
        #if os(iOS)
        return MagHopStyle.minimumTarget
        #else
        switch kind {
        case .link, .dangerLink: 24
        case .chip: 23
        case .main, .plain, .danger: 31
        }
        #endif
    }

    /// The label color of the kind.
    private var foreground: AnyShapeStyle {
        guard isEnabled || kind == .main || kind == .danger else { return AnyShapeStyle(.secondary) }
        switch kind {
        case .main: return AnyShapeStyle(MagHopThemedStyle.actionText)
        case .danger: return AnyShapeStyle(Color.white)
        case .plain, .chip: return AnyShapeStyle(.primary)
        case .link: return AnyShapeStyle(MagHopThemedStyle.accent)
        case .dangerLink: return AnyShapeStyle(MagHopTone.badText)
        }
    }
}

extension ButtonStyle where Self == MacPanelButtonStyle {
    /// A Mac or iPad panel button of `kind`.
    static func macPanel(_ kind: MacPanelButtonStyle.Kind) -> MacPanelButtonStyle {
        MacPanelButtonStyle(kind: kind)
    }
}

/// A Mac panel (`.pref-panel` in design/macos/prefs.css, the `deleteIdentity`,
/// `chat-backup-confirm` and Profile panels of design/macos/prefs.js): a 404 pt sheet on the
/// group surface with 21 pt insets, the 18 pt bold title, the content, and the actions on the
/// trailing edge 20 pt below it.
///
/// On iPad (`.ws-panel` in design/shared/status-wide.css) it is 512 pt wide with 24 pt insets, its
/// text follows the text size, and the content scrolls between the title and the actions when the
/// panel is higher than the window or the space over the keyboard. `padPanelSheet()` sizes its sheet.
struct MacSettingsPanel<Content: View, Accessory: View, Actions: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    /// A text action on the title's line, such as Clear in Personal status.
    @ViewBuilder let accessory: () -> Accessory
    @ViewBuilder let actions: () -> Actions

    #if os(iOS)
    /// The height of the content, which it takes while there is room.
    @ViewState private var contentHeight: CGFloat?
    @ViewState private var headingHeight: CGFloat = 0
    @ViewState private var actionsHeight: CGFloat = 0
    #endif

    /// The title, the content and the actions.
    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 0) {
            heading(font: .system(size: 18, weight: .bold))
            content()
            actionRow
                .padding(.top, 20)
        }
        .padding(21)
        .frame(width: 404)
        .background(MagHopSurface.group.ignoresSafeArea())
        #else
        VStack(alignment: .leading, spacing: 0) {
            heading(font: .title3.weight(.bold))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headingHeight = $0 }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    content()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: contentHeight)
            actionRow
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { actionsHeight = $0 }
                .padding(.top, 14)
        }
        .padding(24)
        .background(alignment: .top) {
            // The height without scrolling, however high the sheet is now.
            Color.clear.preference(key: PadPanelHeight.self, value: contentHeight.map { $0 + headingHeight + actionsHeight + 62 })
        }
        #endif
    }

    /// The title with the action on its line.
    private func heading(font: Font) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(font)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if Accessory.self != EmptyView.self {
                Spacer(minLength: 0)
                accessory()
            }
        }
    }

    /// The actions on the trailing edge.
    private var actionRow: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            actions()
        }
    }
}

#if os(iOS)
/// The height of a `MacSettingsPanel` on iPad without scrolling; nil before it was measured.
private struct PadPanelHeight: PreferenceKey {
    static let defaultValue: CGFloat? = nil

    /// Keeps the height of the panel that is on screen.
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        value = nextValue() ?? value
    }
}

/// Sizes a sheet to the `MacSettingsPanel` in it, also when another panel takes its place.
private struct PadPanelSheet: ViewModifier {
    @ViewState private var height: CGFloat?

    /// The panel in a sheet of 512 pt, on the surface of the panel.
    func body(content: Content) -> some View {
        content
            .onPreferenceChange(PadPanelHeight.self) { height = $0 }
            .frame(idealWidth: 512, maxWidth: .infinity, idealHeight: height)
            .presentationSizing(.fitted)
            // The size of a fitted sheet stays as it opened; a detent follows the panel, up to the
            // height of the window.
            .presentationDetents(height.map { [.height($0)] } ?? [.large])
            .presentationDragIndicator(.hidden)
            .presentationBackground(MagHopSurface.group)
    }
}

extension View {
    /// Shows a `MacSettingsPanel` in a sheet of its size on iPad.
    func padPanelSheet() -> some View {
        modifier(PadPanelSheet())
    }
}
#endif

extension MacSettingsPanel where Accessory == EmptyView {
    /// Creates a panel with the title alone on its line.
    init(title: String, @ViewBuilder content: @escaping () -> Content, @ViewBuilder actions: @escaping () -> Actions) {
        self.init(title: title, content: content, accessory: { EmptyView() }, actions: actions)
    }
}

/// A paragraph of a Mac panel (`.pref-panel .pref-note`): 13 pt secondary text, 10 pt below
/// what comes before it; 16 pt that follow the text size on iPad.
struct MacSettingsPanelNote: View {
    let text: String

    /// The paragraph.
    var body: some View {
        Text(text)
            .font(MagHopDevice.isMac ? .system(size: 13) : .callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 10)
    }
}

extension View {
    /// The one-line field of a Mac panel (`.pref-panel .pref-text`): 15 pt text on the window
    /// background in a 9 pt rounded rectangle with a hairline, red while the entry is invalid. On
    /// iPad the text follows the text size.
    func macSettingsPanelTextField(isInvalid: Bool) -> some View {
        macSettingsTextField(font: MagHopDevice.isMac ? .system(size: 15) : .title3, fill: MagHopSurface.background, isInvalid: isInvalid)
    }

    /// The one-line field of a Mac Settings pane (`.net-field input` in
    /// design/macos/network.css): the panel field at 14 pt on the group surface, which stands
    /// out from the pane.
    func macSettingsPaneTextField(isInvalid: Bool) -> some View {
        macSettingsTextField(font: .system(size: 14), fill: MagHopSurface.field, isInvalid: isInvalid)
    }

    /// A plain field in a 9 pt rounded rectangle with a hairline.
    private func macSettingsTextField(font: Font, fill: MagHopThemedStyle, isInvalid: Bool) -> some View {
        textFieldStyle(.plain)
            .font(font)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isInvalid ? AnyShapeStyle(MagHopStyle.error) : AnyShapeStyle(MagHopThemedStyle.groupStroke), lineWidth: 1)
            }
    }
}
