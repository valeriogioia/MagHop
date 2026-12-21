// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import SwiftUI

/// The buttons of the Mac panels and rows (`.mac-btn` in `design/macos/desktop.css`): a
/// 31 pt capsule with 13 pt semibold text and 15 pt insets. `main` is the primary action
/// fill, `plain` the surface with a hairline, `link` accent text without a fill, `danger` the
/// red fill of a destructive confirmation (`.pref-danger` in `design/macos/prefs.css`).
struct MacPanelButtonStyle: ButtonStyle {
    /// The three looks of the board.
    enum Kind {
        /// The primary action (Review, Add contact, Open System Settings…).
        case main
        /// A secondary action (Cancel).
        case plain
        /// A text action (Show my code, Open QR image…).
        case link
        /// A destructive confirmation (Delete identity).
        case danger
    }

    let kind: Kind

    @Environment(\.isEnabled) private var isEnabled

    /// The capsule or the text, dimmed while pressed or disabled.
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, kind == .link ? 4 : 15)
            .frame(minHeight: kind == .link ? 24 : 31)
            .background {
                switch kind {
                case .main:
                    // Disabled keeps the action's fill, faded, so the footer keeps its shape.
                    Capsule().fill(MagHopThemedStyle.action).opacity(isEnabled ? 1 : 0.4)
                case .plain:
                    Capsule().fill(MagHopSurface.field)
                        .overlay(Capsule().strokeBorder(ConversationStyle.hairline, lineWidth: 1))
                case .link:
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

    /// The label color of the kind.
    private var foreground: AnyShapeStyle {
        guard isEnabled || kind == .main || kind == .danger else { return AnyShapeStyle(.secondary) }
        switch kind {
        case .main: return AnyShapeStyle(MagHopThemedStyle.actionText)
        case .danger: return AnyShapeStyle(Color.white)
        case .plain: return AnyShapeStyle(.primary)
        case .link: return AnyShapeStyle(MagHopThemedStyle.accent)
        }
    }
}

extension ButtonStyle where Self == MacPanelButtonStyle {
    /// A Mac panel button of `kind`.
    static func macPanel(_ kind: MacPanelButtonStyle.Kind) -> MacPanelButtonStyle {
        MacPanelButtonStyle(kind: kind)
    }
}
#endif
