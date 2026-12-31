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

#if os(macOS)
/// A Mac panel (`.pref-panel` in design/macos/prefs.css, the `deleteIdentity`,
/// `chat-backup-confirm` and Profile panels of design/macos/prefs.js): a 404 pt sheet on the
/// group surface with 21 pt insets, the 18 pt bold title, the content, and the actions on the
/// trailing edge 20 pt below it.
struct MacSettingsPanel<Content: View, Accessory: View, Actions: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    /// A text action on the title's line, such as Clear in Personal status.
    @ViewBuilder let accessory: () -> Accessory
    @ViewBuilder let actions: () -> Actions

    /// The title, the content and the actions.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.system(size: 18, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if Accessory.self != EmptyView.self {
                    Spacer(minLength: 0)
                    accessory()
                }
            }
            content()
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                actions()
            }
            .padding(.top, 20)
        }
        .padding(21)
        .frame(width: 404)
        .background(MagHopSurface.group.ignoresSafeArea())
    }
}

extension MacSettingsPanel where Accessory == EmptyView {
    /// Creates a panel with the title alone on its line.
    init(title: String, @ViewBuilder content: @escaping () -> Content, @ViewBuilder actions: @escaping () -> Actions) {
        self.init(title: title, content: content, accessory: { EmptyView() }, actions: actions)
    }
}

/// A paragraph of a Mac panel (`.pref-panel .pref-note`): 13 pt secondary text, 10 pt below
/// what comes before it.
struct MacSettingsPanelNote: View {
    let text: String

    /// The paragraph.
    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 10)
    }
}

extension View {
    /// The one-line field of a Mac panel (`.pref-panel .pref-text`): 15 pt text on the window
    /// background in a 9 pt rounded rectangle with a hairline, red while the entry is invalid.
    func macSettingsPanelTextField(isInvalid: Bool) -> some View {
        macSettingsTextField(size: 15, fill: MagHopSurface.background, isInvalid: isInvalid)
    }

    /// The one-line field of a Mac Settings pane (`.net-field input` in
    /// design/macos/network.css): the panel field at 14 pt on the group surface, which stands
    /// out from the pane.
    func macSettingsPaneTextField(isInvalid: Bool) -> some View {
        macSettingsTextField(size: 14, fill: MagHopSurface.field, isInvalid: isInvalid)
    }

    /// A plain field in a 9 pt rounded rectangle with a hairline.
    private func macSettingsTextField(size: CGFloat, fill: MagHopThemedStyle, isInvalid: Bool) -> some View {
        textFieldStyle(.plain)
            .font(.system(size: size))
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
#endif
