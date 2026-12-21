// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

// The colors and shapes of the conversation screen in each theme (`mvp-messages-*`,
// `mvp-draft-*`, `mvp-attachment-*`, `mvp-message-actions-*` and `mvp-receipt-*` boards, Pop
// and Glass). Pop takes them from the palette (docs/theming.md); Glass keeps the app's original
// colors, so it stays exactly as it was. Views switch values, never view trees, so a theme
// change keeps the draft, the scroll position, the focus and the transfers.

/// The conversation's colors for a theme and a color scheme.
struct ConversationColors {
    /// Whether the colors are Pop's.
    let isPop: Bool
    /// Whether the scheme is Dark.
    let isDark: Bool
    /// The fill of our bubbles: lime in Pop Light, cobalt in Pop Dark, blue in Glass.
    let outgoingFill: Color
    /// The text and symbols in our bubbles.
    let outgoingText: Color
    /// Secondary text in our bubbles (sizes, times of a voice note).
    let outgoingSecondary: Color
    /// The fill of a received bubble: white or graphite in Pop, the group color in Glass.
    let incomingFill: Color
    /// The outline of a received bubble: ink in Pop Light, a dark edge in Pop Dark.
    let incomingEdge: Color
    /// The text of a received bubble.
    let incomingText: Color
    /// The width of the outline of a received bubble.
    let incomingEdgeWidth: CGFloat
    /// Links, quiet actions and symbols on the canvas or in received bubbles.
    let accent: Color
    /// The soft tile behind a symbol in a received bubble or in the draft tray.
    let accentTile: Color
    /// The fill and the glyph of the Send button when it is enabled.
    let action: Color
    /// The glyph on `action`.
    let actionText: Color
    /// The fill and the glyph of the Send button when it is disabled.
    let disabledFill: Color
    /// The glyph of the disabled Send button.
    let disabledText: Color
    /// The glyph of the paperclip.
    let controlGlyph: Color
    /// The outline of the composer field, the paperclip and the outlined cards.
    let hairline: Color
    /// The conversation header behind the status bar and the navigation bar; clear in Glass,
    /// which keeps the system bar.
    let header: Color
    /// The name on the header.
    let headerText: Color
    /// The day chip's fill; clear in Glass.
    let chipFill: Color

    /// The colors of `theme` in `scheme`.
    init(theme: MagHopTheme, scheme: ColorScheme) {
        isPop = theme == .pop
        isDark = scheme == .dark
        let palette = theme.palette(for: scheme)
        let dark = isDark
        if isPop {
            outgoingFill = palette.outgoing
            outgoingText = palette.outgoingText
            outgoingSecondary = palette.outgoingText.opacity(dark ? 0.85 : 0.75)
            incomingFill = palette.incoming
            incomingEdge = palette.edge
            incomingText = palette.ink
            incomingEdgeWidth = 1
            accent = palette.accent
            accentTile = palette.softAccent
            action = palette.action
            actionText = palette.actionText
            disabledFill = palette.hairline
            disabledText = palette.muted
            controlGlyph = palette.ink
            hairline = palette.hairline
            header = palette.header
            headerText = palette.headerText
            chipFill = palette.surface
        } else {
            #if os(macOS)
            // The Mac draws Glass bubbles and Send from the palette, not the system accent, so
            // the thread matches the Appearance preview (UI review, 18).
            outgoingFill = palette.outgoing
            #else
            outgoingFill = MagHopStyle.accent
            #endif
            outgoingText = .white
            outgoingSecondary = Color.white.opacity(0.9)
            incomingFill = MagHopSurface.systemGroup
            incomingEdge = Color.secondary.opacity(0.2)
            incomingText = .primary
            incomingEdgeWidth = 1
            accent = MagHopStyle.accent
            accentTile = MagHopTone.infoFill
            #if os(macOS)
            action = palette.action
            #else
            action = MagHopStyle.accent
            #endif
            actionText = .white
            disabledFill = Color.secondary.opacity(0.15)
            disabledText = .secondary
            controlGlyph = MagHopStyle.accent
            hairline = Color.secondary.opacity(0.2)
            header = .clear
            headerText = .primary
            chipFill = .clear
        }
    }

    /// The tile behind a symbol in our bubble: a darker lime in Pop Light, a light wash on blue
    /// otherwise; `glassOpacity` keeps each Glass control's original white wash.
    func outgoingTile(glassOpacity: Double) -> Color {
        guard isPop else { return Color.white.opacity(glassOpacity) }
        return outgoingText.opacity(isDark ? 0.2 : 0.1)
    }
}

extension EnvironmentValues {
    /// The conversation's colors in the active theme and color scheme.
    var conversationColors: ConversationColors {
        ConversationColors(theme: magHopTheme, scheme: colorScheme)
    }
}

/// A conversation role as a `ShapeStyle` that resolves from the environment, for strokes and
/// foregrounds that must follow theme changes without reading the environment in the view.
struct ConversationStyle: ShapeStyle {
    /// The roles.
    enum Role: Sendable {
        /// The outline of the composer field, the paperclip and outlined cards.
        case hairline
        /// The fill of our bubbles.
        case outgoingFill
        /// The text in our bubbles.
        case outgoingText
    }

    /// The role resolved.
    let role: Role

    /// The color of the role in the environment's theme and color scheme.
    func resolve(in environment: EnvironmentValues) -> Color {
        let colors = environment.conversationColors
        switch role {
        case .hairline: return colors.hairline
        case .outgoingFill: return colors.outgoingFill
        case .outgoingText: return colors.outgoingText
        }
    }

    /// The outline of the composer field, the paperclip and outlined cards.
    static let hairline = ConversationStyle(role: .hairline)
}

/// The outline of a bubble: in Pop, 20 pt corners with a 5 pt corner at the bottom on the
/// sender's side (leading for received, trailing for ours); in Glass, the original 19 pt
/// continuous rounded rectangle. One shape type for both themes keeps the view tree stable.
struct BubbleShape: InsettableShape {
    /// Whether the bubble is ours.
    var outgoing: Bool
    /// Whether the Pop corners apply.
    var isPop: Bool
    /// How far the outline is inset, for `strokeBorder`.
    var insetAmount: CGFloat = 0

    /// Drawn left to right and mirrored in right-to-left layouts.
    var layoutDirectionBehavior: LayoutDirectionBehavior { .mirrors }

    /// The outline in `rect`.
    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard isPop else {
            return RoundedRectangle(cornerRadius: MagHopStyle.groupRadius - insetAmount, style: .continuous).path(in: rect)
        }
        let large = 20 - insetAmount
        let small = max(0, 5 - insetAmount)
        let radii = RectangleCornerRadii(
            topLeading: large,
            bottomLeading: outgoing ? large : small,
            bottomTrailing: outgoing ? small : large,
            topTrailing: large
        )
        return UnevenRoundedRectangle(cornerRadii: radii, style: .continuous).path(in: rect)
    }

    /// The same outline inset by `amount`.
    func inset(by amount: CGFloat) -> BubbleShape {
        var shape = self
        shape.insetAmount += amount
        return shape
    }
}
