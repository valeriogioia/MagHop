// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

// The colors and shapes of the conversation screen in each theme (`mvp-messages-*`,
// `mvp-draft-*`, `mvp-attachment-*`, `mvp-message-actions-*` and `mvp-receipt-*` boards, Pop
// and Glass). Pop takes them from the palette (docs/theming.md); Glass keeps the app's original
// colors, so it stays exactly as it was. Views switch values, never view trees, so a theme
// change keeps the draft, the scroll position, the focus and the transfers.
//
// iPhone Duo has colors of its own (design/duo/README.md, Components and states; the values are
// those of design/ipad/shared/base.css with design/duo/duo.css over it): our bubbles are cobalt
// in both Pop schemes, and the header is as neutral as the canvas. Every other device keeps its
// colors.

/// The conversation's colors for a theme and a color scheme.
struct ConversationColors {
    /// Whether the colors are Pop's.
    let isPop: Bool
    /// Whether the scheme is Dark.
    let isDark: Bool
    /// The fill of our bubbles: lime in Pop Light, cobalt in Pop Dark, blue in Glass. On iPhone
    /// Duo cobalt in both Pop schemes.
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
    /// which keeps the system bar. On iPhone Duo Pop's is the canvas.
    let header: Color
    /// The name on the header.
    let headerText: Color
    /// Whether the header is dark in both schemes, as Pop's is except on iPhone Duo: its status
    /// bar, symbols and secondary text are then light.
    let hasDarkHeader: Bool
    /// The symbols on the header.
    let headerGlyph: Color
    /// The day chip's fill; clear in Glass.
    let chipFill: Color
    /// Whether our bubbles are lime, with dark text.
    private let isOutgoingLime: Bool

    /// The colors of `theme` in `scheme`, on iPhone Duo when `isDuo` is set.
    init(theme: MagHopTheme, scheme: ColorScheme, isDuo: Bool = false) {
        isPop = theme == .pop
        isDark = scheme == .dark
        isOutgoingLime = isPop && !isDark && !isDuo
        let palette = theme.palette(for: scheme)
        let dark = isDark
        if isPop {
            // iPhone Duo has the cobalt bubbles of Pop Dark in both schemes.
            let sent = isDuo ? theme.palette(for: .dark) : palette
            outgoingFill = sent.outgoing
            outgoingText = sent.outgoingText
            outgoingSecondary = sent.outgoingText.opacity(isOutgoingLime ? 0.75 : 0.85)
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
            header = isDuo ? palette.canvas : palette.header
            headerText = isDuo ? palette.ink : palette.headerText
            hasDarkHeader = !isDuo
            headerGlyph = headerText
            chipFill = palette.surface
        } else if isDuo {
            // Glass on iPhone Duo takes the roles of its boards, not the system's colors.
            outgoingFill = palette.outgoing
            outgoingText = palette.outgoingText
            outgoingSecondary = palette.outgoingText.opacity(0.9)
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
            controlGlyph = palette.accent
            hairline = palette.edge
            header = .clear
            headerText = palette.ink
            hasDarkHeader = false
            headerGlyph = palette.accent
            chipFill = .clear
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
            hasDarkHeader = false
            headerGlyph = accent
            chipFill = .clear
        }
    }

    /// The tile behind a symbol in our bubble: a darker lime in Pop Light, a light wash on blue
    /// otherwise; `glassOpacity` keeps each Glass control's original white wash.
    func outgoingTile(glassOpacity: Double) -> Color {
        guard isPop else { return Color.white.opacity(glassOpacity) }
        return outgoingText.opacity(isOutgoingLime ? 0.1 : 0.2)
    }
}

extension EnvironmentValues {
    /// The conversation's colors in the active theme and color scheme, and on this device: the
    /// one place where the colors of iPhone Duo are switched on, whatever its pose.
    var conversationColors: ConversationColors {
        ConversationColors(theme: magHopTheme, scheme: colorScheme, isDuo: isDuo)
    }
}

extension View {
    /// Gives `.primary` and `.secondary` inside the view the two text colors of iPhone Duo, the
    /// ink and the muted color of the palette: the system's own secondary text is too faint on
    /// the canvas and on the selected chat, where both are white. Nothing changes elsewhere.
    ///
    /// - Parameter isSelected: Whether the text lies on the fill of the selected chat.
    func duoTextColors(isSelected: Bool = false) -> some View {
        modifier(DuoTextColors(isSelected: isSelected))
    }
}

/// See `View.duoTextColors(isSelected:)`. iPhone Duo can be found a second after the first launch,
/// so only the values change and the view stays the same.
private struct DuoTextColors: ViewModifier {
    let isSelected: Bool
    @Environment(\.isDuo) private var isDuo
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The content, with the text colors on iPhone Duo.
    func body(content: Content) -> some View {
        let palette = theme.palette(for: scheme)
        content.foregroundStyle(
            isDuo ? AnyShapeStyle(isSelected ? .white : palette.ink) : AnyShapeStyle(.primary),
            isDuo ? AnyShapeStyle(isSelected ? .white : palette.muted) : AnyShapeStyle(.secondary)
        )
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
/// continuous rounded rectangle. A bubble that shows a photo has 12/5 pt corners in both themes on
/// iPhone and the Mac, so the whole photo, 4 pt inside, stays within the outline (RM-084). One
/// shape type for both themes keeps the view tree stable.
struct BubbleShape: InsettableShape {
    /// Whether the bubble is ours.
    var outgoing: Bool
    /// Whether the Pop corners apply.
    var isPop: Bool
    /// Whether it frames a photo with 12/5 pt corners (`ConversationLayout.framesPhotos(in:)`).
    var picture = false
    /// How far the outline is inset, for `strokeBorder`.
    var insetAmount: CGFloat = 0

    /// Drawn left to right and mirrored in right-to-left layouts.
    var layoutDirectionBehavior: LayoutDirectionBehavior { .mirrors }

    /// The outline in `rect`.
    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        #if os(macOS)
        // The Mac boards (desktop.css .bubble): 17/5 pt for text and 12/5 pt for a picture in
        // both themes, the tight corner toward the sender.
        let large = (picture ? 12 : 17) - insetAmount
        #else
        guard isPop || picture else {
            return RoundedRectangle(cornerRadius: MagHopStyle.groupRadius - insetAmount, style: .continuous).path(in: rect)
        }
        let large = (picture ? 12 : 20) - insetAmount
        #endif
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

/// The type of the conversation. On the Mac the boards' SF Pro sizes at standard size: 17 pt
/// contact name, 12 pt activity, 15 pt message text, 11.5 pt times and receipts. iOS keeps
/// its Dynamic Type styles.
enum ConversationType {
    #if os(macOS)
    /// The contact's name in the header.
    static func headerName(pop: Bool) -> Font { .system(size: 17, weight: pop ? .bold : .semibold) }
    /// The activity under it.
    static let headerStatus = Font.system(size: 12)
    /// The message text.
    static let body = Font.system(size: 15)
    /// A message title.
    static let title = Font.system(size: 15, weight: .semibold)
    /// Times, receipts and notes beside a message.
    static let secondary = Font.system(size: 11.5)
    #else
    /// The contact's name in the header.
    static func headerName(pop: Bool) -> Font { .headline.weight(pop ? .heavy : .semibold) }
    /// The contact's name in the header of iPhone Duo (design/duo/thread.css `.dt-who strong`,
    /// 20 pt on the cover display).
    static func duoHeaderName(pop: Bool) -> Font { .title3.weight(pop ? .heavy : .bold) }
    /// The activity under it.
    static let headerStatus = Font.caption
    /// The message text.
    static let body = Font.body
    /// A message title.
    static let title = Font.subheadline.weight(.semibold)
    /// Times, receipts and notes beside a message.
    static let secondary = Font.caption
    #endif
}
